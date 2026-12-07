require 'pdf/core'

module Charred
  # Pure-Ruby PDF 1.7 AcroForm builder on top of Prawn / PDF::Core.
  #
  # Adds interactive text fields (single-line and multiline) and checkboxes
  # directly to a Prawn::Document without external binaries or extra gems.
  # Pre-filled fields receive explicit Normal Appearance (/AP /N) streams so
  # values render reliably in every viewer (Acrobat, Chrome, Firefox, Preview,
  # Ghostscript) even before editing, while /NeedAppearances true ensures
  # viewers regenerate appearances when edited.
  class AcroForm
    # PDF Field Flags (ISO 32000-1 Table 221 & Table 228)
    FLAG_MULTILINE = 1 << 12 # Bit 13: Multiline text field
    ANNOT_PRINT    = 1 << 2  # Bit 3:  Print annotation when printing page

    # Standard WinAnsi width approximations (in 1/1000 em) for Times-Roman
    # used only to compute clean pre-filled appearance stream alignment/wrapping.
    AVG_CHAR_WIDTH = 0.48
    NARROW_CHARS   = 'iIljft1!|.,:;\'"` '.freeze
    WIDE_CHARS     = 'mwMWGOQD@%&#'.freeze

    def initialize(pdf)
      @pdf = pdf
      @fields = []
      @used_names = {}
      @tiro_ref = nil
      @helv_ref = nil
      @cb_on_ref = nil
      @cb_off_ref = nil
      @finalized = false
    end

    # Adds a fillable text field in absolute PDF page coordinates:
    # rect = [llx, lly, urx, ury] (origin at bottom-left of page).
    def text_field(name:, rect:, value: nil, font_size: 10, align: :left,
                   multiline: false, font: :tiro, max_len: nil, auto_shrink: false)
      field_name = unique_name(name)
      str_val = value.nil? ? '' : value.to_s
      llx, lly, urx, ury = rect.map(&:to_f)
      width  = urx - llx
      height = ury - lly

      font_key = (font == :helv) ? :Helv : :TiRo
      ensure_fonts!

      # Determine effective font size for pre-filled appearance rendering
      render_size = font_size.to_f
      if auto_shrink && !str_val.empty? && !multiline
        est_w = estimate_text_width(str_val, render_size)
        avail = [width - 2.0, 4.0].max
        if est_w > avail
          render_size = [(render_size * (avail / est_w)), 5.5].max.round(2)
        end
      end

      da_size = (auto_shrink && !multiline) ? 0 : font_size
      da_str = "/#{font_key} #{format_num(da_size)} Tf 0.08 0.08 0.08 rg"

      q_val = case align
              when :center then 1
              when :right  then 2
              else 0
              end

      ff_val = multiline ? FLAG_MULTILINE : 0

      dict = {
        Type: :Annot,
        Subtype: :Widget,
        FT: :Tx,
        T: pdf_text_string(field_name),
        Rect: [llx.round(2), lly.round(2), urx.round(2), ury.round(2)],
        P: current_page_ref,
        F: ANNOT_PRINT,
        DA: PDF::Core::LiteralString.new(da_str),
        Q: q_val,
        BS: { W: 0, S: :S }
      }
      dict[:Ff] = ff_val if ff_val != 0
      dict[:MaxLen] = max_len if max_len

      unless str_val.empty?
        # PDF multiline text values use CR (\r) as line separator
        pdf_val = multiline ? str_val.gsub("\r\n", "\r").gsub("\n", "\r") : str_val
        dict[:V] = pdf_text_string(pdf_val)
        dict[:AP] = {
          N: build_text_appearance(str_val, width, height, font_key, render_size, align, multiline)
        }
      end

      widget_ref = store.ref(dict)
      attach_widget(widget_ref)
      widget_ref
    end

    # Adds a clickable checkbox in absolute PDF page coordinates:
    # rect = [llx, lly, urx, ury].
    # Unchecked state is completely transparent so underlying circles/lines show.
    # Checked state draws a clean filled dark dot centered inside the rect.
    def checkbox(name:, rect:, checked: false)
      field_name = unique_name(name)
      llx, lly, urx, ury = rect.map(&:to_f)
      ensure_checkbox_appearances!

      state = checked ? :Yes : :Off
      dict = {
        Type: :Annot,
        Subtype: :Widget,
        FT: :Btn,
        T: pdf_text_string(field_name),
        Rect: [llx.round(2), lly.round(2), urx.round(2), ury.round(2)],
        P: current_page_ref,
        F: ANNOT_PRINT,
        V: state,
        AS: state,
        BS: { W: 0, S: :S },
        AP: {
          N: {
            Yes: @cb_on_ref,
            Off: @cb_off_ref
          }
        }
      }

      widget_ref = store.ref(dict)
      attach_widget(widget_ref)
      widget_ref
    end

    # Writes the document-level /AcroForm dictionary into the PDF catalog.
    # Must be called once after all fields have been added and before pdf.render.
    def finalize!
      return if @finalized || @fields.empty?
      @finalized = true

      ensure_fonts!
      acroform = store.ref(
        Fields: @fields,
        NeedAppearances: true,
        DA: PDF::Core::LiteralString.new('/TiRo 9 Tf 0.08 0.08 0.08 rg'),
        DR: {
          Font: {
            TiRo: @tiro_ref,
            Helv: @helv_ref
          }
        }
      )

      store.root.data[:AcroForm] = acroform
    end

    private

    def store
      @pdf.state.store
    end

    def current_page_ref
      @pdf.page.dictionary
    end

    def attach_widget(widget_ref)
      page_data = current_page_ref.data
      annots = page_data[:Annots]
      if annots.nil?
        page_data[:Annots] = [widget_ref]
      elsif annots.is_a?(PDF::Core::Reference)
        annots.data << widget_ref
      else
        annots << widget_ref
      end
      @fields << widget_ref
    end

    def unique_name(raw_name)
      # Periods are hierarchical separators in PDF AcroForm field names; avoid them.
      base = raw_name.to_s.gsub(/[^A-Za-z0-9_-]/, '_')
      if !@used_names.key?(base)
        @used_names[base] = 1
        base
      else
        idx = @used_names[base] += 1
        "#{base}_#{idx}"
      end
    end

    def ensure_fonts!
      return if @tiro_ref && @helv_ref

      @tiro_ref = store.ref(
        Type: :Font,
        Subtype: :Type1,
        BaseFont: :'Times-Roman',
        Encoding: :WinAnsiEncoding
      )
      @helv_ref = store.ref(
        Type: :Font,
        Subtype: :Type1,
        BaseFont: :Helvetica,
        Encoding: :WinAnsiEncoding
      )
    end

    def ensure_checkbox_appearances!
      return if @cb_on_ref && @cb_off_ref

      # Empty transparent XObject stream for /Off state
      @cb_off_ref = store.ref(
        Type: :XObject,
        Subtype: :Form,
        BBox: [0, 0, 10, 10],
        Resources: {}
      )
      @cb_off_ref.stream << ''

      # Crisp filled circle (centered at 5,5 with radius 3.35) using 4 cubic Beziers.
      # kappa = 4/3 * (sqrt(2) - 1) ~= 0.55228475; r * kappa = 1.85
      r = 3.35
      k = (r * 0.55228475).round(3)
      cx = 5.0
      cy = 5.0
      dot_stream = [
        'q',
        '0.10 0.10 0.10 rg',
        format('%.3f %.3f m', cx + r, cy),
        format('%.3f %.3f %.3f %.3f %.3f %.3f c', cx + r, cy + k, cx + k, cy + r, cx, cy + r),
        format('%.3f %.3f %.3f %.3f %.3f %.3f c', cx - k, cy + r, cx - r, cy + k, cx - r, cy),
        format('%.3f %.3f %.3f %.3f %.3f %.3f c', cx - r, cy - k, cx - k, cy - r, cx, cy - r),
        format('%.3f %.3f %.3f %.3f %.3f %.3f c', cx + k, cy - r, cx + r, cy - k, cx + r, cy),
        'f',
        'Q'
      ].join("\n")

      @cb_on_ref = store.ref(
        Type: :XObject,
        Subtype: :Form,
        BBox: [0, 0, 10, 10],
        Resources: {}
      )
      @cb_on_ref.stream << dot_stream
    end

    def build_text_appearance(text, width, height, font_key, font_size, align, multiline)
      font_ref = (font_key == :Helv) ? @helv_ref : @tiro_ref
      lines = if multiline
                wrap_lines(text, width - 3.0, font_size)
              else
                [text.gsub(/[\r\n]+/, ' ')]
              end

      # Shrink multiline font slightly if content exceeds vertical box height
      eff_size = font_size.to_f
      if multiline && lines.length > 1
        line_h = eff_size * 1.18
        while (lines.length * line_h > height - 2.0) && eff_size > 5.5
          eff_size = (eff_size - 0.5).round(2)
          lines = wrap_lines(text, width - 3.0, eff_size)
          line_h = eff_size * 1.18
        end
      end

      ops = []
      ops << '/Tx BMC'
      ops << 'q'
      ops << format('0 0 %.2f %.2f re W n', width, height)
      ops << 'BT'
      ops << "/#{font_key} #{format_num(eff_size)} Tf"
      ops << '0.08 0.08 0.08 rg'

      if multiline
        leading = (eff_size * 1.18).round(2)
        y = height - eff_size - 1.0
        lines.each do |line|
          break if y < -eff_size * 0.3
          x = aligned_x(line, width, eff_size, align)
          ops << format('1 0 0 1 %.2f %.2f Tm (%s) Tj', x, y, escape_winansi(line))
          y -= leading
        end
      else
        line = lines.first.to_s
        x = aligned_x(line, width, eff_size, align)
        # Vertically center text baseline nicely inside single-line rect
        y = ((height - eff_size * 0.72) / 2.0).clamp(0.5, height - eff_size * 0.65)
        ops << format('1 0 0 1 %.2f %.2f Tm (%s) Tj', x, y, escape_winansi(line))
      end

      ops << 'ET'
      ops << 'Q'
      ops << 'EMC'

      ap_ref = store.ref(
        Type: :XObject,
        Subtype: :Form,
        BBox: [0, 0, width.round(2), height.round(2)],
        Resources: {
          Font: { font_key => font_ref }
        }
      )
      ap_ref.stream << ops.join("\n")
      ap_ref
    end

    def aligned_x(line, width, font_size, align)
      case align
      when :center
        tw = estimate_text_width(line, font_size)
        [((width - tw) / 2.0), 0.5].max
      when :right
        tw = estimate_text_width(line, font_size)
        [(width - tw - 1.5), 0.5].max
      else
        1.5
      end
    end

    def estimate_text_width(str, font_size)
      total = 0.0
      str.each_char do |ch|
        if NARROW_CHARS.include?(ch)
          total += 0.28
        elsif WIDE_CHARS.include?(ch)
          total += 0.74
        elsif ch =~ /[A-Z]/
          total += 0.64
        else
          total += AVG_CHAR_WIDTH
        end
      end
      total * font_size
    end

    def wrap_lines(text, max_width, font_size)
      max_w = [max_width, 10.0].max
      result = []
      text.to_s.split(/\r?\n/, -1).each do |para|
        if para.empty?
          result << ''
          next
        end
        current = ''
        para.split(/\s+/).each do |word|
          candidate = current.empty? ? word : "#{current} #{word}"
          if !current.empty? && estimate_text_width(candidate, font_size) > max_w
            result << current
            current = word
          else
            current = candidate
          end
        end
        result << current unless current.empty?
      end
      result
    end

    def pdf_text_string(str)
      s = str.to_s
      if s.ascii_only?
        PDF::Core::LiteralString.new(s)
      else
        # UTF-16BE with BOM for full Unicode support in PDF form values
        bom = "\xFE\xFF".b
        utf16 = s.encode('UTF-16BE', invalid: :replace, undef: :replace).b
        PDF::Core::ByteString.new(bom + utf16)
      end
    end

    def escape_winansi(str)
      # Transliterate common smart punctuation then encode to Windows-1252 for Type1 WinAnsi
      cleaned = str.to_s
                   .gsub(/[\u2018\u2019]/, "'")
                   .gsub(/[\u201C\u201D]/, '"')
                   .gsub(/[\u2013\u2014]/, '-')
                   .encode('Windows-1252', invalid: :replace, undef: :replace, replace: '?')
                   .b
      cleaned.gsub('\\', '\\\\').gsub('(', '\\(').gsub(')', '\\)')
    end

    def format_num(n)
      f = n.to_f
      (f == f.to_i) ? f.to_i.to_s : format('%.2f', f).sub(/0+$/, '').sub(/\.$/, '')
    end
  end
end
