class Purchase < ApplicationRecord
  has_one_attached :receipt

  # --- Normalizaciones (antes de validar) ---
  before_validation :normalize_fields
  before_validation :coerce_items_array

  # --- Validaciones base ---
  validates :rut, presence: true, length: { minimum: 9, maximum: 13 }
  validate  :rut_chileno_valido
  validates :date, presence: true
  validates :total, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  validate :total_consistente_con_items, if: -> { items.present? && total.present? }

  # --- API helpers ---
  def items_total
    Array(items).sum { |it| it["subtotal"].to_f }
  end

  def as_json(options = {})
    super({ only: [:id, :store_name, :rut, :date, :total, :created_at],
            methods: [:items_total] }.merge(options || {})).merge("items" => Array(items))
  end

  private

  def normalize_fields
    self.store_name = store_name.to_s.strip.presence
    self.rut        = rut.to_s.strip.upcase
    if date.is_a?(String)
      parts = date.scan(/\d{1,4}/).map(&:to_i)
      self.date =
        if parts.size >= 3
          if parts[0] > 31
            Date.new(parts[0], parts[1], parts[2]) rescue nil
          else
            Date.new(parts[2], parts[1], parts[0]) rescue nil
          end
        end
    end
    if total.is_a?(String)
      self.total = total.tr(".", "").tr(",", ".").to_f rescue nil
    end
  end

  def coerce_items_array
    self.items = [] if items.blank?
    self.items = JSON.parse(items) if items.is_a?(String) && items.strip.start_with?("[")
    self.items = Array(items).map do |it|
      {
        "quantity"   => it["quantity"].to_i,
        "name"       => it["name"].to_s.strip,
        "unit_price" => to_price_cl(it["unit_price"] || it["price"]),
        "discount"   => to_price_cl(it["discount"]) || 0.0,
        "subtotal"   => to_price_cl(it["subtotal"])
      }
    end
  rescue JSON::ParserError
    self.items = []
  end

  def to_price_cl(x)
    return nil if x.nil?
    s = x.to_s.gsub(/[^\d,\.]/, "")
    if s.count(".") >= 1 && s.count(",") == 0 && s.size > 4
      s = s.delete(".")
    else
      p = s.split(",")
      p[0] = p[0].gsub(".", "")
      s = p.join(".")
    end
    Float(s) rescue nil
  end

  def rut_chileno_valido
    r = rut.to_s.gsub(/\./, "")
    return errors.add(:rut, "formato inválido") unless r =~ /\A\d{1,2}\d{3}\d{3}-[\dkK]\z/
    cuerpo, dv = r.split("-")
    dv_calc = calcula_dv(cuerpo.to_i)
    errors.add(:rut, "no válido") unless dv_calc.casecmp(dv).zero?
  end

  def calcula_dv(num)
    suma = 0
    mult = 2
    num.to_s.reverse.chars.each do |c|
      suma += c.to_i * mult
      mult = (mult == 7 ? 2 : mult + 1)
    end
    res = 11 - (suma % 11)
    return "0" if res == 11
    return "K" if res == 10
    res.to_s
  end

  def total_consistente_con_items
    suma = items_total
    tol = [suma.abs * 0.01, 10.0].max
    if (suma - total.to_f).abs > tol
      errors.add(:total, "no cuadra con suma de ítems (#{suma.round(2)})")
    end
  end
end
