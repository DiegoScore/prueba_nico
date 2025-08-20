require "json"
require "httparty"

class AiReceiptExtractor
  def initialize(raw_text)
    @raw_text  = raw_text.to_s[0, 15_000]
    @provider  = (ENV["AI_PROVIDER"] || "gemini").downcase
  end

  def extract
    h =
      case @provider
      when "gemini" then extract_with_gemini
      end

    h = normalize(h)
    return h if h.present? && (h["total"] || h["store_name"].present?)

    normalize(extract_basic(@raw_text))
  rescue => e
    Rails.logger.error("AI extract error: #{e.message}")
    normalize(extract_basic(@raw_text))
  end

  private

  # ---------- Gemini ----------
  def extract_with_gemini
    api_key = ENV.fetch("GEMINI_API_KEY")
    url  = "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=#{api_key}"

    body = {
      contents: [
        { role: "user", parts: [ { text: <<~PROMPT
          Eres un parser de boletas chilenas. Devuelve SOLO un JSON válido:
          {
            "store_name": "Nombre de la tienda",
            "rut": "XX.XXX.XXX-X",
            "date": "YYYY-MM-DD",
            "total": 12345.67,
            "items": [
              {"quantity":1,"name":"producto","unit_price":1000.0,"discount":0.0,"subtotal":1000.0}
            ]
          }
          Texto:
          \"\"\"#{@raw_text}\"\"\"
        PROMPT
                                 } ] }
      ],
      generationConfig: { response_mime_type: "application/json" }
    }

    r = HTTParty.post(
      url,
      headers: { "Content-Type" => "application/json" },
      body: body.to_json
    )

    text = r.dig("candidates", 0, "content", "parts", 0, "text").to_s
    JSON.parse(text)
  end

  # ---------- Utilidades ----------
  def find_json(s)
    m = s.match(/\{.*\}/m)
    m ? m[0] : "{}"
  end

  def normalize(h)
    h ||= {}
    h["rut"]   = normalize_rut(h["rut"].to_s)
    h["date"]  = normalize_date(h["date"].to_s)
    h["total"] = normalize_total(h["total"])

    h["items"] = Array(h["items"]).map do |it|
      {
        "quantity"   => (it["quantity"] || it["qty"] || 1).to_i,
        "name"       => normalize_item_name(it["name"]),
        "unit_price" => normalize_total(it["unit_price"] || it["price"]),
        "discount"   => normalize_total(it["discount"]) || 0.0,
        "subtotal"   => normalize_total(it["subtotal"])
      }
    end

    {
      "store_name" => h["store_name"].to_s.strip.presence || "Desconocida",
      "rut"        => h["rut"],
      "date"       => h["date"],
      "total"      => h["total"] || 0.0,
      "items"      => h["items"]
    }
  end

  def normalize_rut(rut)
    s = rut.gsub(/[^0-9kK]/, "")
    return nil if s.empty?
    body = s[0..-2]
    dv   = s[-1]
    body_rev = body.reverse.scan(/.{1,3}/).join(".").reverse
    "#{body_rev}-#{dv.upcase}"
  end

  def normalize_date(d)
    return nil if d.blank?
    if d =~ /\A\d{4}-\d{2}-\d{2}\z/
      d
    else
      parts = d.scan(/\d{1,4}/).map(&:to_i)
      if parts.size >= 3
        y, m, dd =
          if parts[0] > 31
            [parts[0], parts[1], parts[2]] # YYYY-MM-DD
          else
            [parts[2], parts[1], parts[0]] # DD-MM-YYYY
          end
        "%04d-%02d-%02d" % [y, m, dd]
      end
    end
  rescue
    nil
  end

  def normalize_total(x)
    return nil if x.nil?
    s = x.to_s.tr(".", "").tr(",", ".")
    Float(s) rescue nil
  end

  # ---------- Fallback heurístico (sin IA) ----------
  def extract_basic(text)
    t = text.to_s

    store_name = detect_store_name(t)

    # RUT, fecha y total
    rut = t[/\b\d{1,2}\.?\d{3}\.?\d{3}-[0-9kK]\b/]
    date =
      t[/\b(20\d{2})[-\/.](\d{1,2})[-\/.](\d{1,2})\b/] ||    # YYYY-MM-DD
      t[/\b(\d{1,2})[-\/.](\d{1,2})[-\/.](20\d{2})\b/]       # DD-MM-YYYY

    total_str =
      t[/TOTAL\s*[:=]?\s*\$?\s*[\d\.\,]+/i] ||
      t[/\bTotal\s*\$?\s*[\d\.\,]+\b/i]
    total_val =
      if total_str
        s = total_str.gsub(/[^\d,\.]/, "").tr(".", "").tr(",", ".")
        (Float(s) rescue nil)
      end

    # Ítems
    items = extract_items_from_text(t)
    items = extract_items_loose(t) if items.empty?

    {
      "store_name" => (store_name.presence || nil),
      "rut"        => rut,
      "date"       => date,
      "total"      => total_val,
      "items"      => items
    }
  end

  def detect_store_name(t)
    known = t[/\b(LIDER|JUMBO|UNIMARC|SANTA\s?ISABEL|OK\s?MARKET|TOTTUS|FALABELLA|RIPLEY|PARIS|EASY|SODIMAC|ABC\s?DIN|LA\s?POLAR|COPEC|SHELL|CRUZ\s?VERDE|SALCO\s?BRAND|FARMACIA|SUPERMERCADO|SUPERMARKET|DON\s+MAT[IÍ]AS|CARNES\s+DON\s+MAT[IÍ]AS)\b/i]
    return known.to_s.upcase.gsub(/\s+/, " ") if known

    bad_tokens = /RUT|S\.I\.I|BOLETA|ELECTR|N[º°#]|GIRO|DIRECCI[ÓO]N|COMUNA|CIUDAD|FONO|VENDEDOR|FECHA|FORMA\s+DE\s+PAGO|SUCURSAL|NETO|IVA|TOTAL|TIMBRE/i
    lines = t.split("\n").map(&:strip).reject(&:empty?)

    anchor  = lines.index { |l| l =~ /GIRO|RUT/i } || 0
    window  = lines[[anchor - 5, 0].max..[anchor + 3, lines.size - 1].min] || []
    candidates = (window + lines[0, 6]).uniq.select do |l|
      l.length.between?(4, 40) && l == l.upcase && l !~ bad_tokens
    end

    best = candidates.find { |l| l =~ /CARNES|PANADER|FARMACIA|MARKET|SUPERMERCADO/i } ||
           candidates.find { |l| l.split(/\s+/).size >= 2 } ||
           candidates.first

    best&.gsub(/\s+/, " ")
  end

  def extract_items_from_text(t)
    lines = t.to_s.split("\n").map(&:strip).reject(&:empty?)

    header_re = %r{
      CANT\.?                       # "CANT" o "CANT."
      .*?
      I[ÍI]T?EM                     # ITEM o ÍTEM
      .*?
      (?:VALOR\s*U\.?|P\.?\s*U\.?|PRECIO\s*U\.?) # valor unitario
      .*?
      (?:DESC\.?|DESCTO\.?|DESCUENTO)?           # descuento opcional
      .*?
      SUBTOTAL
    }ix

    header_idx = lines.index { |l| l =~ header_re }
    return [] unless header_idx

    end_idx = lines.index { |l| l =~ /\b(NETO|IVA|TOTAL|TIMBRE)\b/i } || lines.length
    body    = lines[(header_idx + 1)...end_idx] || []

    parse_item_lines(body)
  end

  def parse_item_lines(body_lines)
    lines = body_lines.map { |l|
      l = l.gsub(/\bS0\b|\bSO\b/i, "$ 0")
      l = l.gsub(/\$(\d)/, '$ \1')
      l
    }

    items = []
    i = 0
    while i < lines.length
      line = lines[i]

      qty = line[/^\s*(\d+)\b/, 1]&.to_i

      money_strs = line.scan(/(?:\$)?\s*[\d\.\,]+/).map(&:strip)
      money_vals = money_strs.map { |s| to_price(s) }.compact

      looks_like_row = qty || money_vals.any?
      unless looks_like_row
        i += 1
        next
      end

      name = line.
        gsub(/^\s*\d+\b/, "").
        gsub(/(?:\$)?\s*[\d\.\,]+/, "").
        gsub(/\b(VALOR\s*U\.?|P\.?\s*U\.?|PRECIO\s*U\.?|DESC\.?|DESCTO\.?|DESCUENTO|SUBTOTAL)\b/i, "").
        gsub(/\s{2,}/, " ").strip

      if i > 0
        prev = lines[i - 1].to_s.strip
        prev_starts_with_qty = prev =~ /^\s*\d+\b/
        prev_ends_with_price = prev =~ /(?:\$)?\s*[\d\.\,]+\s*$/
        if !prev_starts_with_qty && !prev_ends_with_price && prev.length.between?(3, 24) && prev == prev.upcase
          name = "#{prev} #{name}".strip
        end
      end

      if (i + 1) < lines.length
        nxt = lines[i + 1]
        next_starts_with_qty = nxt =~ /^\s*\d+\b/
        next_ends_with_price = nxt =~ /(?:\$)?\s*[\d\.\,]+\s*$/
        if !next_starts_with_qty && !next_ends_with_price && nxt.size < 64
          name = "#{name} #{nxt}".strip
          i += 1
        end
      end

      unit_price = discount = subtotal = nil
      case money_vals.length
      when 3
        unit_price, discount, subtotal = money_vals[-3], money_vals[-2], money_vals[-1]
        discount = 0.0 if discount && subtotal && discount > subtotal
      when 2
        unit_price, subtotal = money_vals[-2], money_vals[-1]
        discount = 0.0
      when 1
        subtotal = money_vals[-1]
        discount = 0.0
      else
        if (i + 1) < lines.length
          look = lines[i + 1]
          more_vals = look.scan(/(?:\$)?\s*[\d\.\,]+/).map { |s| to_price(s) }.compact
          if more_vals.length >= 2
            unit_price, subtotal = more_vals[-2], more_vals[-1]
            discount = 0.0
            i += 1 unless look =~ /^\s*\d+\b/
          end
        end
      end

      if unit_price.nil? && subtotal && qty && qty > 0
        unit_price = (subtotal / qty.to_f).round(2)
      end

      if qty && unit_price
        expected = (unit_price * qty).round(2)
        subtotal = expected if subtotal.nil? || (expected - subtotal).abs <= 1.0
      end

      if name.present? || subtotal || unit_price
        items << {
          "quantity"   => (qty || 1),
          "name"       => normalize_item_name(name),
          "unit_price" => unit_price,
          "discount"   => discount || 0.0,
          "subtotal"   => subtotal
        }
      end

      i += 1
    end

    items.select { |it| it["name"].present? || it["subtotal"].to_f > 0.0 }
  end

  def extract_items_loose(t)
    lines = t.to_s.split("\n").map(&:strip).reject(&:empty?)
    items = []
    i = 0
    while i < lines.length
      line = lines[i]
      qty = line[/^\s*(\d+)\b/, 1]&.to_i
      unless qty
        i += 1
        next
      end

      money_strs = line.scan(/(?:\$)?\s*[\d\.\,]+/).map(&:strip)
      money_vals = money_strs.map { |s| to_price(s) }.compact

      name = line.
        gsub(/^\s*\d+\b/, "").
        gsub(/(?:\$)?\s*[\d\.\,]+/, "").
        gsub(/\b(VALOR\s*U\.?|P\.?\s*U\.?|PRECIO\s*U\.?|DESC\.?|DESCTO\.?|DESCUENTO|SUBTOTAL)\b/i, "").
        gsub(/\s{2,}/, " ").strip

      if (i + 1) < lines.length
        nxt = lines[i + 1]
        next_starts_with_qty = nxt =~ /^\s*\d+\b/
        next_ends_with_price = nxt =~ /(?:\$)?\s*[\d\.\,]+\s*$/
        if !next_starts_with_qty && !next_ends_with_price && nxt.size < 64
          name = "#{name} #{nxt}".strip
          i += 1
        end
      end

      unit_price = discount = subtotal = nil
      case money_vals.length
      when 3
        unit_price, discount, subtotal = money_vals[-3], money_vals[-2], money_vals[-1]
        discount = 0.0 if discount && subtotal && discount > subtotal
      when 2
        unit_price, subtotal = money_vals[-2], money_vals[-1]
        discount = 0.0
      when 1
        subtotal = money_vals[-1]
        discount = 0.0
      end

      if unit_price.nil? && subtotal && qty && qty > 0
        unit_price = (subtotal / qty.to_f).round(2)
      end
      if qty && unit_price
        expected = (unit_price * qty).round(2)
        subtotal = expected if subtotal.nil? || (expected - subtotal).abs <= 1.0
      end

      if name.present? || subtotal || unit_price
        items << {
          "quantity"   => (qty || 1),
          "name"       => normalize_item_name(name),
          "unit_price" => unit_price,
          "discount"   => discount || 0.0,
          "subtotal"   => subtotal
        }
      end

      i += 1
    end

    items.select { |it| it["name"].present? || it["subtotal"].to_f > 0.0 }
  end

  # ---------- Helpers precios/nombres ----------
  def to_price(s)
    return nil unless s
    clean = s.to_s.gsub(/[^\d,\.]/, "")

    if clean.count(".") == 1 && clean.size > 4
      clean = clean.delete(".")
    else
      parts = clean.split(",")
      parts[0] = parts[0].gsub(".", "")
      clean = parts.join(".")
    end

    Float(clean) rescue nil
  end

  def normalize_item_name(s)
    s.to_s.gsub(/\s{2,}/, " ")
     .gsub(/[^A-ZÁÉÍÓÚÑ0-9\-\.\s]/i, "")
     .strip.upcase
  end
end
