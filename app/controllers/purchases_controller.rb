class PurchasesController < ApplicationController
  def new
    @purchase = Purchase.new
  end

  def create
    @purchase = Purchase.new
    uploaded = params.dig(:purchase, :receipt)

    unless uploaded.present?
      redirect_to new_purchase_path, alert: "Debes adjuntar un archivo PDF/JPG/PNG." and return
    end

    # OCR + IA
    raw_text = OcrService.new(uploaded).extract_text
    data     = AiReceiptExtractor.new(raw_text).extract

    @purchase.store_name = data["store_name"]
    @purchase.rut        = data["rut"]
    @purchase.date       = data["date"]
    @purchase.total      = data["total"]
    @purchase.items      = data["items"]

    if data.blank? || (@purchase.store_name.blank? && @purchase.total.blank?)
      flash.now[:alert] = "No se pudo extraer información con IA (¿API key?). Completa los campos manualmente."
    else
      flash.now[:notice] = "Datos precargados desde OCR + IA. Revisa y corrige si es necesario."
    end

    blob = ActiveStorage::Blob.create_and_upload!(
      io:          uploaded.tempfile,
      filename:    uploaded.original_filename,
      content_type: uploaded.content_type
    )
    @purchase.receipt.attach(blob)

    render :confirm
  end

  def save
    @purchase = Purchase.new(purchase_params)

    if params[:purchase][:receipt].present? && !@purchase.receipt.attached?
      @purchase.receipt.attach(params[:purchase][:receipt])
    end

    if @purchase.save
      redirect_to purchases_path, notice: "Compra registrada."
    else
      flash.now[:alert] = @purchase.errors.full_messages.join(", ").presence || "Revisa los campos requeridos."
      render :confirm, status: :unprocessable_content
    end
  end

  def index
    @purchases = Purchase.order(created_at: :desc).limit(100)
  end

  private

  def purchase_params
    permitted = params.require(:purchase).permit(
      :store_name, :rut, :date, :total, :receipt, :items_json,
      items: [:quantity, :name, :unit_price, :discount, :subtotal]
    )

    permitted[:total] = to_price_cl(permitted[:total]) if permitted.key?(:total)

    items =
      if permitted[:items_json].present?
        begin
          JSON.parse(permitted[:items_json])
        rescue JSON::ParserError
          []
        end
      else
        Array(permitted[:items])
      end

    permitted[:items] = items
    permitted.except(:items_json)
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
end
