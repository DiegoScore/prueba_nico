require "open3"
require "shellwords"
require "mini_magick"

class OcrService
  TMP_DIR = Rails.root.join("tmp", "receipts")

  def initialize(source)
    @source = source
  end

  def extract_text
    path = materialize_to_tmp(@source)
    ext  = File.extname(path).downcase

    text =
      if ext == ".pdf"
        from_pdf(path)
      else
        from_image(path)
      end

    text = normalize_text(text)

    if text.length < 80 && ext != ".pdf"
      text = from_image(path, psm: 3, threshold: "50%")
      text = normalize_text(text)
    end

    debug_out = path.sub(/#{Regexp.escape(ext)}$/, ".ocr.txt")
    File.write(debug_out, text) rescue nil

    text
  end

  private

  def materialize_to_tmp(src)
    FileUtils.mkdir_p(TMP_DIR)
    dest =
      case src
      when ActionDispatch::Http::UploadedFile
        TMP_DIR.join("#{SecureRandom.hex}#{File.extname(src.original_filename.to_s)}").to_s
      when ActiveStorage::Attachment
        TMP_DIR.join("#{SecureRandom.hex}#{File.extname(src.filename.to_s)}").to_s
      when ActiveStorage::Blob
        TMP_DIR.join("#{SecureRandom.hex}#{File.extname(src.filename.to_s)}").to_s
      else
        TMP_DIR.join("#{SecureRandom.hex}").to_s
      end

    case src
    when ActionDispatch::Http::UploadedFile
      FileUtils.cp(src.tempfile.path, dest)
    when ActiveStorage::Attachment, ActiveStorage::Blob
      File.open(dest, "wb") { |f| f.write(src.download) }
    else
      raise ArgumentError, "Fuente no soportada para OCR"
    end
    dest
  end

  def from_pdf(pdf_path)
    txt_path = pdf_path.sub(/\.pdf$/i, ".txt")
    run!("pdftotext -layout #{sh(pdf_path)} #{sh(txt_path)}")
    txt = File.exist?(txt_path) ? File.read(txt_path, encoding: "UTF-8") : ""

    return txt unless txt.blank?

    prefix = pdf_path.sub(/\.pdf$/i, "")
    run!("pdftoppm -r 300 -gray -png #{sh(pdf_path)} #{sh(prefix)}")
    Dir["#{prefix}-*.png"].sort.map { |img| tesseract(img) }.join("\n")
  end

  def from_image(img_path, psm: 6, threshold: "60%")
    pre = preprocess(img_path, threshold:)
    tesseract(pre, psm:)
  end

  def preprocess(src_path, threshold:)
    out = src_path.sub(/\.[^.]+$/, ".pre.png")
    image = MiniMagick::Image.open(src_path)
    image.colorspace "Gray"
    image.density 300
    image.resize "200%"
    image.strip
    image.auto_orient
    begin
      image.deskew "40%"
    rescue
    end
    image.normalize
    image.threshold threshold
    image.write(out)
    out
  end

  def tesseract(image_path, psm: 6)
    base = image_path
    run!("tesseract #{sh(image_path)} #{sh(base)} -l spa+eng --oem 1 --psm #{psm}")
    File.read("#{base}.txt", encoding: "UTF-8")
  rescue
    ""
  end

  def normalize_text(t)
    t.to_s.encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
     .gsub(/\r/, "")
     .gsub(/[^\S\n]+/, " ")
     .gsub(/\n{3,}/, "\n\n")
     .strip
  end

  def run!(cmd)
    stdout, stderr, status = Open3.capture3(cmd)
    raise "[OCR] Error: #{stderr}" unless status.success?
    stdout
  end

  def sh(s) = Shellwords.escape(s.to_s)
end
