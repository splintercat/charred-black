require 'prawn'
require 'prawn/templates'
require_relative 'acroform'

# Generates an editable (AcroForm) Burning Wheel Gold character sheet PDF
# directly in pure Ruby via Prawn/PDF::Core.
#
# Note on future architecture:
# Right now fields are placed programmatically onto the flat `data/gold.pdf`
# background via `Charred::AcroForm` so everything stays self-contained with
# zero external PDF binaries. If the layout ever changes significantly or
# additional sheet variants are added, an alternative worth considering later
# is maintaining a visually-authored fillable template PDF and populating it
# via a form-filling library (such as HexaPDF or pdftk/pdf-forms) before
# appending Page 3.
class CharSheet
  # Exact measured horizontal pitch between adjacent ZapfDingbats bubbles in gold.pdf
  SKILL_BUBBLE_DX = 6.40
  STAT_BUBBLE_DX  = 6.76
  ARMOR_BUBBLE_DX = 7.77

  def initialize(character)
    @character = character || {}
    @t1 = 16
    @t2 = 12
    @t2b = 10
    @t3 = 10
    @t3b = 8
    @caliban = 'data/caliban.ttf'
    @bauerbodoni = 'data/bauerbodoni.ttf'
    @mediaeval = 'public/fonts/post-mediaeval.ttf'
  end

  def render_trait(pdf, name, trait)
    trait_type = {
      'die' => 'Die',
      'call_on' => 'Call-on',
      'character' => 'Character'
    }[trait['type']]

    trait_desc = trait['desc']

    pdf.font @mediaeval
    pdf.text name.to_s, size: @t2
    pdf.move_down 5

    pdf.font @bauerbodoni
    pdf.text trait_type.to_s, size: @t3b

    if trait_desc
      pdf.move_down 5
      pdf.text trait_desc.to_s, width: 200, size: @t2b
    end

    pdf.move_down 10
  end

  def render_questions(pdf, name, questions)
    pdf.font @mediaeval
    pdf.text name.to_s, size: @t2

    pdf.font @bauerbodoni
    questions.each do |q|
      pdf.move_down 5
      yes = q['answer']
      pdf.text "#{q['question']} #{yes ? 'Yes.' : 'No.'}", size: @t2b
    end

    pdf.move_down 10
  end

  def render(logger, data)
    pdf = Prawn::Document.new(template: 'data/gold.pdf')
    form = Charred::AcroForm.new(pdf)

    # Page 1: Character Index, Beliefs, Instincts, Traits, Relationships,
    #         Gear, Artha & Epiphanies, Notes/Spells, Skills Being Learned, Practice Log
    pdf.go_to_page(1)
    build_page_1(form)

    # Page 2: Stats, Attributes, Reputations/Affiliations, PTGS & Wounds,
    #         Skills (26), Weapons & Armor
    pdf.go_to_page(2)
    build_page_2(form)

    # Page 3+: Traits Reference & Attribute Questions (plus any overflow skills > 26)
    build_reference_pages(pdf, data)

    form.finalize!
    pdf.render
  end

  private

  # ---------------------------------------------------------------------------
  # Page 1
  # ---------------------------------------------------------------------------
  def build_page_1(form)
    stats = @character['stats'] || {}
    traits = @character['traits'] || []
    lifepaths = @character['lifepaths'] || []

    # Character Index
    form.text_field(name: 'char_name', rect: [40, 521, 118, 538],
                    value: @character['name'], font_size: 12, auto_shrink: true)
    form.text_field(name: 'char_stock', rect: [120, 521, 198, 538],
                    value: @character['stock'].to_s.capitalize, font_size: 12, auto_shrink: true)
    form.text_field(name: 'char_age', rect: [201, 521, 278, 538],
                    value: @character['age'], font_size: 12)
    form.text_field(name: 'char_lifepaths', rect: [281, 495, 390, 538],
                    value: lifepaths.join(', '), font_size: 9, multiline: true)

    form.text_field(name: 'char_alias', rect: [40, 498, 118, 509.5], font_size: 8.5)
    form.text_field(name: 'char_homeland', rect: [120, 498, 198, 509.5], font_size: 8.5)
    form.text_field(name: 'char_features', rect: [201, 498, 278, 509.5], font_size: 8.5)

    # Beliefs (1, 2, 3, Special) with F/P/D Artha checkboxes
    belief_rows = [
      ['belief_1',       468.6, 458, 483],
      ['belief_2',       443.4, 433, 457],
      ['belief_3',       418.2, 408, 432],
      ['belief_special', 391.9, 376, 406]
    ]
    belief_rows.each do |prefix, cb_y, y0, y1|
      add_fpd_checkboxes(form, prefix, cb_y)
      form.text_field(name: prefix, rect: [87, y0, 390, y1], font_size: 8.5, multiline: true)
    end

    # Instincts (1, 2, 3) with F/P/D Artha checkboxes
    instinct_rows = [
      ['instinct_1', 343.5, 333, 358],
      ['instinct_2', 318.3, 308, 332],
      ['instinct_3', 293.1, 278, 307]
    ]
    instinct_rows.each do |prefix, cb_y, y0, y1|
      add_fpd_checkboxes(form, prefix, cb_y)
      form.text_field(name: prefix, rect: [87, y0, 390, y1], font_size: 8.5, multiline: true)
    end

    # Traits
    character_traits = traits.select { |t| t[1] == 'character' }.map { |t| t[0] }
    die_traits       = traits.select { |t| t[1] == 'die' }.map { |t| t[0] }
    call_on_traits   = traits.select { |t| t[1] == 'call_on' }.map { |t| t[0] }

    form.text_field(name: 'traits_character', rect: [40, 196, 155, 250],
                    value: character_traits.join(', '), font_size: 8.5, multiline: true)
    form.text_field(name: 'traits_die', rect: [158, 196, 273, 250],
                    value: die_traits.join(', '), font_size: 8.5, multiline: true)
    form.text_field(name: 'traits_call_on', rect: [276, 196, 390, 242],
                    value: call_on_traits.join(', '), font_size: 8.5, multiline: true)

    # Relationships, Circles, Named Circles, Enemy Circles
    # Reputations (first 3) and Affiliations (first 3) go to their dedicated
    # Page 2 slots; any overflow is appended here so nothing is ever lost.
    rels = Array(@character['relationships']).dup
    overflow_reps = Array(@character['reputations'])[3..-1] || []
    overflow_affs = Array(@character['affiliations'])[3..-1] || []
    rels.concat(overflow_reps).concat(overflow_affs)

    form.text_field(name: 'relationships', rect: [40, 108, 126, 173],
                    value: rels.join("\n"), font_size: 8.5, multiline: true)
    form.text_field(name: 'circles',       rect: [129, 108, 214, 173], font_size: 8.5, multiline: true)
    form.text_field(name: 'named_circles', rect: [217, 108, 302, 173], font_size: 8.5, multiline: true)
    form.text_field(name: 'enemy_circles', rect: [305, 108, 390, 173], font_size: 8.5, multiline: true)

    # Gear, Possessions and Property
    gear = Array(@character['gear']) + Array(@character['property'])
    form.text_field(name: 'gear_property', rect: [42, 42, 348, 92],
                    value: gear.join(', '), font_size: 9, multiline: true)

    # Artha and Epiphanies: Main Pools (Fate, Persona, Deeds)
    form.text_field(name: 'artha_fate',    rect: [450.5, 524.0, 468.5, 542.0], font_size: 11, align: :center)
    form.text_field(name: 'artha_persona', rect: [515.0, 524.0, 533.0, 542.0], font_size: 11, align: :center)
    form.text_field(name: 'artha_deeds',   rect: [591.2, 524.0, 609.2, 542.0], font_size: 11, align: :center)

    # Artha and Epiphanies: 8 Skill Artha Trackers (2 rows x 4 cols)
    artha_cols = [
      { skill_x0: 438.0, skill_x1: 495.0, cx: [443.7, 461.9, 480.1], dy_off: 1.5 },
      { skill_x0: 521.0, skill_x1: 578.0, cx: [526.7, 544.9, 563.1], dy_off: 0.0 },
      { skill_x0: 605.0, skill_x1: 662.0, cx: [610.9, 629.1, 647.3], dy_off: 0.0 },
      { skill_x0: 688.0, skill_x1: 745.0, cx: [693.7, 711.9, 730.1], dy_off: 0.0 }
    ]
    tracker_idx = 0
    [488.0, 455.2].each_with_index do |base_cy, row_idx|
      base_skill_y = (row_idx == 0) ? 505.5 : 472.7
      artha_cols.each do |col|
        tracker_idx += 1
        sy = base_skill_y + col[:dy_off]
        cy = base_cy + col[:dy_off]
        form.text_field(name: "artha_skill_#{tracker_idx}_name",
                        rect: [col[:skill_x0], sy, col[:skill_x1], sy + 11.0],
                        font_size: 7.5, auto_shrink: true)
        %w[f p d].each_with_index do |kind, k_idx|
          x = col[:cx][k_idx]
          form.text_field(name: "artha_skill_#{tracker_idx}_#{kind}",
                          rect: [x + 1.0, cy + 1.0, x + 13.9, cy + 13.9],
                          font_size: 8.5, align: :center)
        end
      end
    end

    # Notes, Spells and Other Miscellanea
    form.text_field(name: 'notes_spells', rect: [412, 276, 750, 424],
                    font_size: 9, multiline: true)

    # Skills Being Learned: 6 Aptitudes (10 - Stat exponent)
    aptitude_defs = [
      ['aptitude_perception', 'perception', 464],
      ['aptitude_will',       'will',       514],
      ['aptitude_agility',    'agility',    570],
      ['aptitude_speed',      'speed',      625],
      ['aptitude_power',      'power',      679],
      ['aptitude_forte',      'forte',      730]
    ]
    aptitude_defs.each do |field_name, stat_key, x0|
      stat_exp = stats[stat_key] ? stats[stat_key][1] : nil
      apt_val = stat_exp ? (10 - stat_exp.to_i) : ''
      form.text_field(name: field_name, rect: [x0, 241.0, x0 + 14.0, 251.5],
                      value: apt_val, font_size: 8.5, align: :center)
    end

    # Skills Being Learned: 10 rows (5 left, 5 right)
    sbl_row_ys = [210.5, 190.8, 171.2, 151.5, 131.9]
    sbl_cols = [
      { line_x0: 424.9, line_x1: 520.6, apt_x: 524.0, bub_cx: 550.56 },
      { line_x0: 599.1, line_x1: 694.8, apt_x: 698.3, bub_cx: 724.79 }
    ]
    sbl_idx = 0
    sbl_cols.each do |col|
      sbl_row_ys.each do |ry|
        sbl_idx += 1
        form.text_field(name: format('sbl_%02d_name', sbl_idx),
                        rect: [col[:line_x0], ry + 0.5, col[:line_x1], ry + 13.5],
                        font_size: 8.5, auto_shrink: true)
        form.text_field(name: format('sbl_%02d_aptitude', sbl_idx),
                        rect: [col[:apt_x] + 1.5, ry + 1.5, col[:apt_x] + 15.5, ry + 15.5],
                        font_size: 9.5, align: :center)
        # 3 rows x 4 columns of test bubbles toward aptitude
        t_num = 0
        3.times do |br|
          cy = (ry + 13.66) - (br * 5.04)
          4.times do |bc|
            t_num += 1
            cx = col[:bub_cx] + (bc * SKILL_BUBBLE_DX)
            centered_checkbox(form, format('sbl_%02d_test_%02d', sbl_idx, t_num), cx, cy, 4.4)
          end
        end
      end
    end

    # Practice Log
    form.text_field(name: 'practice_log', rect: [412, 42, 695, 102],
                    font_size: 9, multiline: true)
  end

  def add_fpd_checkboxes(form, prefix, baseline_y)
    # Measured centers of the three open circles in `(F: ○ P: ○ D: ○)`
    cy = baseline_y + 2.18
    [['f', 49.08], ['p', 62.52], ['d', 76.68]].each do |kind, cx|
      centered_checkbox(form, "#{prefix}_#{kind}", cx, cy, 4.8)
    end
  end

  def centered_checkbox(form, name, cx, cy, size)
    half = size / 2.0
    form.checkbox(name: name, rect: [cx - half, cy - half, cx + half, cy + half])
  end

  # ---------------------------------------------------------------------------
  # Page 2
  # ---------------------------------------------------------------------------
  def build_page_2(form)
    stats = @character['stats'] || {}
    attrs = @character['attributes'] || {}

    # --- STATS (6 stats: Will, Power, Agility, Perception, Forte, Speed) ---
    stat_specs = [
      { key: 'will',       shade: [89.5, 535.9],  exp: [100.0, 536.0], artha_x: 129.1, artha_y: 529.0,
        diff_y: 520.1, chal_y: 514.3, left_x: 49.5, bub_x: 86.9, right_x: 115.8 },
      { key: 'power',      shade: [201.0, 535.9], exp: [211.5, 536.0], artha_x: 240.1, artha_y: 529.0,
        diff_y: 523.9, chal_y: 518.1, left_x: 161.0, bub_x: 198.4, right_x: 227.3 },
      { key: 'agility',    shade: [311.3, 535.9], exp: [321.8, 536.0], artha_x: 351.1, artha_y: 529.0,
        diff_y: 523.9, chal_y: 518.1, left_x: 271.3, bub_x: 308.7, right_x: 337.6 },
      { key: 'perception', shade: [89.2, 497.3],  exp: [99.7, 497.5],  artha_x: 129.1, artha_y: 489.5,
        diff_y: 483.5, chal_y: 477.7, left_x: 49.8, bub_x: 87.2, right_x: 116.1 },
      { key: 'forte',      shade: [201.0, 497.3], exp: [211.5, 497.5], artha_x: 240.1, artha_y: 489.5,
        diff_y: 485.2, chal_y: 479.4, left_x: 161.0, bub_x: 198.4, right_x: 227.3 },
      { key: 'speed',      shade: [311.3, 497.3], exp: [321.8, 497.5], artha_x: 351.1, artha_y: 489.5,
        diff_y: 485.2, chal_y: 479.4, left_x: 271.3, bub_x: 308.7, right_x: 337.6 }
    ]

    stat_specs.each do |sp|
      val = stats[sp[:key]] || ['', '']
      prefix = "stat_#{sp[:key]}"
      add_shade_and_exp(form, prefix, sp[:shade], sp[:exp], val[0], val[1])
      add_tri_artha(form, prefix, sp[:artha_x], sp[:artha_y])
      add_test_row(form, "#{prefix}_diff", sp[:diff_y], sp[:left_x], sp[:bub_x], sp[:right_x])
      add_test_row(form, "#{prefix}_chal", sp[:chal_y], sp[:left_x], sp[:bub_x], sp[:right_x])
    end

    # Stride & Mounted Stride
    stride_val = attrs['stride'] ? attrs['stride'][1] : ''
    form.text_field(name: 'attr_stride', rect: [293.0, 462.5, 313.0, 473.0],
                    value: stride_val, font_size: 9, align: :center)
    form.text_field(name: 'attr_mounted_stride', rect: [359.0, 462.5, 379.0, 473.0],
                    font_size: 9, align: :center)

    # --- ATTRIBUTES ---
    # Emotional attribute (auto-populated into custom attribute slot 1 if present)
    emo_name = ''
    emo_val = ['', '']
    ['Spite', 'Grief', 'Greed', 'Faith', 'Hatred', 'Ancestral Taint'].each do |emo|
      unless attrs[emo.downcase].nil?
        emo_name = (emo == 'Ancestral Taint') ? 'Taint' : emo
        emo_val = attrs[emo.downcase]
        break
      end
    end

    # Attributes with Routine / Difficult / Challenge test tracks + Artha circles
    tracked_attrs = [
      { key: 'health', val: attrs['health'], shade: [87.3, 431.5], exp: [97.8, 431.8],
        artha_x: 129.1, artha_y: 416.5, rout_y: 417.5, diff_y: 411.7, chal_y: 405.9,
        left_x: 49.5, bub_x: 86.9, right_x: 115.8 },
      { key: 'steel', val: attrs['steel'], shade: [87.3, 386.4], exp: [97.8, 386.7],
        artha_x: 129.1, artha_y: 377.0, rout_y: 376.5, diff_y: 370.7, chal_y: 364.9,
        left_x: 49.5, bub_x: 86.9, right_x: 115.8 },
      { key: 'circles', val: attrs['circles'], shade: [89.5, 330.8], exp: [100.0, 331.2],
        artha_x: 129.1, artha_y: 316.5, rout_y: 315.9, diff_y: 310.1, chal_y: 304.3,
        left_x: 49.5, bub_x: 86.9, right_x: 115.8 },
      { key: 'resources', val: attrs['resources'], shade: [89.5, 284.5], exp: [100.0, 284.9],
        artha_x: 160.6, artha_y: 276.0, rout_y: 269.6, diff_y: 263.8, chal_y: 258.0,
        left_x: 49.5, bub_x: 86.9, right_x: 115.8 },
      { key: 'custom_1', val: emo_val, name_rect: [161.5, 432.5, 198.0, 443.5], name_val: emo_name,
        shade: [199.4, 433.3], exp: [209.9, 433.6],
        artha_x: 240.1, artha_y: 416.5, rout_y: 421.8, diff_y: 416.0, chal_y: 410.2,
        left_x: 161.5, bub_x: 198.9, right_x: 227.8 },
      { key: 'custom_2', val: ['', ''], name_rect: [161.5, 381.9, 198.0, 392.9], name_val: '',
        shade: [199.4, 382.7], exp: [209.9, 383.0],
        artha_x: 240.1, artha_y: 377.0, rout_y: 371.2, diff_y: 365.4, chal_y: 359.6,
        left_x: 161.5, bub_x: 198.9, right_x: 227.8 }
    ]

    tracked_attrs.each do |sp|
      val = sp[:val] || ['', '']
      prefix = "attr_#{sp[:key]}"
      if sp[:name_rect]
        form.text_field(name: "#{prefix}_name", rect: sp[:name_rect],
                        value: sp[:name_val], font_size: 8.5, auto_shrink: true)
      end
      add_shade_and_exp(form, prefix, sp[:shade], sp[:exp], val[0], val[1])
      add_tri_artha(form, prefix, sp[:artha_x], sp[:artha_y])
      add_test_row(form, "#{prefix}_rout", sp[:rout_y], sp[:left_x], sp[:bub_x], sp[:right_x])
      add_test_row(form, "#{prefix}_diff", sp[:diff_y], sp[:left_x], sp[:bub_x], sp[:right_x])
      add_test_row(form, "#{prefix}_chal", sp[:chal_y], sp[:left_x], sp[:bub_x], sp[:right_x])
    end

    # Hesitation, Reflexes, Mortal Wound
    hes_val = attrs['hesitation'] ? attrs['hesitation'][1] : ''
    form.text_field(name: 'attr_hesitation', rect: [83.0, 353.0, 106.0, 363.5],
                    value: hes_val, font_size: 9, align: :center)

    ref_val = attrs['reflexes'] || ['', '']
    add_shade_and_exp(form, 'attr_reflexes', [314.4, 431.5], [324.9, 431.8], ref_val[0], ref_val[1])

    mw_val = attrs['mortal wound'] || ['', '']
    add_shade_and_exp(form, 'attr_mortal_wound', [313.4, 381.0], [323.9, 381.3], mw_val[0], mw_val[1])

    # Reputations (3 dedicated lines) & Affiliations (3 dedicated lines)
    reps = Array(@character['reputations'])
    [330.4, 316.8, 303.2].each_with_index do |ry, idx|
      form.text_field(name: "reputation_#{idx + 1}", rect: [209.0, ry - 2.0, 273.5, ry + 8.5],
                      value: reps[idx], font_size: 7.5, auto_shrink: true)
    end

    affs = Array(@character['affiliations'])
    [332.0, 318.4, 304.8].each_with_index do |ry, idx|
      form.text_field(name: "affiliation_#{idx + 1}", rect: [311.5, ry - 2.0, 390.0, ry + 8.5],
                      value: affs[idx], font_size: 7.5, auto_shrink: true)
    end

    # Resources Tax circle & Cash / Funds / Loans
    form.text_field(name: 'resources_tax', rect: [131.5, 263.7, 146.7, 278.9],
                    font_size: 10, align: :center)
    form.text_field(name: 'resources_cash',  rect: [224.0, 283.5, 389.0, 294.0], font_size: 8)
    form.text_field(name: 'resources_funds', rect: [258.0, 270.0, 389.0, 280.5], font_size: 8)
    form.text_field(name: 'resources_loans', rect: [247.0, 256.5, 389.0, 267.0], font_size: 8)

    # --- PHYSICAL TOLERANCES GRAYSCALE (PTGS) ---
    ptgs = @character['ptgs'] || {}
    tol_by_coord = Hash.new { |h, k| h[k] = [] }
    %w[Su Li Mi Se Tr Mo].each do |tol|
      coord = ptgs[tol.downcase]
      tol_by_coord[coord.to_i] << tol if coord
    end

    (1..16).each do |coord|
      col_x0 = 79.9 + ((coord - 1) * 19.5)
      col_x1 = col_x0 + 19.5
      val = tol_by_coord[coord].join('/')
      form.text_field(name: "ptgs_tol_b#{coord}", rect: [col_x0 + 0.8, 222.2, col_x1 - 0.8, 235.6],
                      value: val, font_size: 8.5, align: :center, auto_shrink: true)

      # 3 vertical injury bubbles per coordinate
      inj_cx = 89.40 + ((coord - 1) * 19.5)
      [199.20, 191.20, 183.20].each_with_index do |cy, j|
        centered_checkbox(form, "ptgs_b#{coord}_injury_#{j + 1}", inj_cx, cy, 7.2)
      end
    end

    # Wound Table (6 rows x 5 editable columns)
    wound_rows = [
      ['superficial', 132.4, 145.7],
      ['light',       119.3, 132.4],
      ['midi',        106.1, 119.3],
      ['severe',       92.9, 106.1],
      ['traumatic',    79.8,  92.9],
      ['mortal',       66.6,  79.8]
    ]
    wound_cols = [
      ['obstacle_penalties', 142.4, 198.3],
      ['wounded_dice',       198.3, 254.2],
      ['recovery_1',         254.2, 300.1],
      ['recovery_2',         300.1, 346.0],
      ['recovery_3',         346.0, 391.9]
    ]
    wound_rows.each do |w_name, y0, y1|
      wound_cols.each do |c_name, x0, x1|
        form.text_field(name: "wound_#{w_name}_#{c_name}",
                        rect: [x0 + 1.0, y0 + 0.8, x1 - 1.0, y1 - 0.8],
                        font_size: 7.5, align: :center)
      end
    end

    # --- SKILLS (26 rows: 13 left, 13 right) ---
    skills = Array(@character['skills'])
    skill_cols = [
      { offset: 0,  name_x0: 410.0, name_x1: 505.5, shade_x: 508.5, exp_x: 518.5, bub_cx: 543.12 },
      { offset: 13, name_x0: 589.0, name_x1: 684.5, shade_x: 687.6, exp_x: 697.6, bub_cx: 722.22 }
    ]

    skill_cols.each do |col|
      13.times do |row|
        idx = col[:offset] + row
        skill_num = idx + 1
        prefix = format('skill_%02d', skill_num)
        skill_def = skills[idx]
        s_name  = skill_def ? skill_def[0] : ''
        s_shade = skill_def ? skill_def[1] : ''
        s_exp   = skill_def ? skill_def[2] : ''

        shade_y = 529.3 - (row * 20.25)

        form.text_field(name: "#{prefix}_name",
                        rect: [col[:name_x0], shade_y - 0.5, col[:name_x1], shade_y + 11.5],
                        value: s_name, font_size: 9.5, auto_shrink: true)
        form.text_field(name: "#{prefix}_shade",
                        rect: [col[:shade_x], shade_y, col[:shade_x] + 7.7, shade_y + 7.7],
                        value: s_shade, font_size: 7.5, align: :center, max_len: 1)
        form.text_field(name: "#{prefix}_exp",
                        rect: [col[:exp_x], shade_y - 0.5, col[:exp_x] + 15.5, shade_y + 10.5],
                        value: s_exp, font_size: 9.5, align: :center)

        # R / D / C test bubbles (4 per row)
        [['r', 540.48], ['d', 535.38], ['c', 530.28]].each do |kind, base_cy|
          cy = base_cy - (row * 20.25)
          4.times do |b|
            cx = col[:bub_cx] + (b * SKILL_BUBBLE_DX)
            centered_checkbox(form, "#{prefix}_#{kind}_#{b + 1}", cx, cy, 4.4)
          end
        end
      end
    end

    # --- WEAPONS AND ARMOR ---
    # Melee Weapons (5 rows; row 1 is pre-printed Bare fist with Add/VA/WS/Length)
    melee_row_ys = [214.3, 200.0, 186.3, 171.9, 157.7]
    melee_row_ys.each_with_index do |my, idx|
      row_num = idx + 1
      prefix = "melee_#{row_num}"
      if idx > 0
        form.text_field(name: "#{prefix}_name", rect: [414.0, my - 1.0, 470.0, my + 11.0],
                        font_size: 8, auto_shrink: true)
      end

      # I, M, S shade boxes + damage values
      [['i', 472.9], ['m', 505.2], ['s', 538.3]].each do |dmg, sx|
        form.text_field(name: "#{prefix}_#{dmg}_shade",
                        rect: [sx, my, sx + 9.2, my + 9.7],
                        font_size: 8, align: :center, max_len: 1)
        form.text_field(name: "#{prefix}_#{dmg}_val",
                        rect: [sx + 10.0, my - 0.8, sx + 25.0, my + 10.5],
                        font_size: 8.5, align: :center)
      end

      if idx > 0
        form.text_field(name: "#{prefix}_add",    rect: [565.5, my - 1.0, 578.5, my + 11.0], font_size: 8, align: :center)
        form.text_field(name: "#{prefix}_va",     rect: [581.5, my - 1.0, 594.0, my + 11.0], font_size: 8, align: :center)
        form.text_field(name: "#{prefix}_ws",     rect: [596.5, my - 1.0, 610.5, my + 11.0], font_size: 8, align: :center)
        form.text_field(name: "#{prefix}_length", rect: [613.0, my - 1.0, 658.0, my + 11.0], font_size: 8, align: :center, auto_shrink: true)
      end
    end

    # Missile Weapons (2 blocks)
    missile_blocks = [
      { num: 1, sq_y: 110.2, range_y: 99.3, name_rect: [536.0, 134.0, 610.5, 145.0],
        dof_xs: [564.5, 583.5, 602.5] },
      { num: 2, sq_y: 63.4,  range_y: 52.5, name_rect: [414.0, 86.5, 530.0, 97.5],
        dof_xs: [566.5, 585.5, 604.5] }
    ]
    missile_blocks.each do |mb|
      prefix = "missile_#{mb[:num]}"
      sy = mb[:sq_y]
      ry = mb[:range_y]
      form.text_field(name: "#{prefix}_name", rect: mb[:name_rect], font_size: 8, auto_shrink: true)

      [['i', 416.6], ['m', 448.9], ['s', 482.0]].each do |dmg, sx|
        form.text_field(name: "#{prefix}_#{dmg}_shade",
                        rect: [sx, sy, sx + 9.2, sy + 9.7],
                        font_size: 8, align: :center, max_len: 1)
        form.text_field(name: "#{prefix}_#{dmg}_val",
                        rect: [sx + 10.0, sy - 0.8, sx + 26.5, sy + 10.5],
                        font_size: 8.5, align: :center)
      end

      form.text_field(name: "#{prefix}_va", rect: [511.8, sy - 1.2, 527.6, sy + 10.6],
                      font_size: 8.5, align: :center)
      form.text_field(name: "#{prefix}_ammo", rect: [534.5, sy - 1.5, 609.5, sy + 14.5],
                      font_size: 7.5, multiline: true)

      form.text_field(name: "#{prefix}_range_optimal", rect: [481.5, ry, 496.0, ry + 9.0], font_size: 7.5, align: :center)
      form.text_field(name: "#{prefix}_range_extreme", rect: [525.5, ry, 538.5, ry + 9.0], font_size: 7.5, align: :center)
      %w[i m s].each_with_index do |dof, di|
        dx = mb[:dof_xs][di]
        form.text_field(name: "#{prefix}_dof_#{dof}", rect: [dx, ry, dx + 12.5, ry + 9.0], font_size: 7.5, align: :center)
      end
    end

    # Armor (7 locations: dice checkboxes + armor type text)
    armor_rows = [
      ['head',      128.8, 6, 709.0],
      ['torso',     119.8, 7, 709.0],
      ['right_arm', 110.8, 6, 718.5],
      ['left_arm',  101.8, 6, 718.5],
      ['right_leg',  92.8, 6, 718.5],
      ['left_leg',   83.8, 6, 718.5],
      ['shield',     72.1, 5, 718.5]
    ]
    armor_rows.each do |loc, ay, dice_count, type_x0|
      cy = ay + 2.48
      dice_count.times do |d|
        cx = 626.88 + (d * ARMOR_BUBBLE_DX)
        centered_checkbox(form, "armor_#{loc}_die_#{d + 1}", cx, cy, 5.4)
      end
      form.text_field(name: "armor_#{loc}_type",
                      rect: [type_x0, ay - 0.8, 753.0, ay + 7.8],
                      font_size: 7, auto_shrink: true)
    end

    # Clumsy Weight
    form.text_field(name: 'clumsy_stealthy',   rect: [661.0, 50.8, 684.0, 59.5], font_size: 7.5, align: :center)
    form.text_field(name: 'clumsy_speed',      rect: [714.0, 50.8, 740.0, 59.5], font_size: 7.5, align: :center)
    form.text_field(name: 'clumsy_perception', rect: [661.0, 37.3, 684.0, 46.0], font_size: 7.5, align: :center)
    form.text_field(name: 'clumsy_agility',    rect: [714.0, 37.3, 740.0, 46.0], font_size: 7.5, align: :center)
  end

  def add_shade_and_exp(form, prefix, shade_xy, exp_xy, shade_val, exp_val)
    sx, sy = shade_xy
    ex, ey = exp_xy
    form.text_field(name: "#{prefix}_shade",
                    rect: [sx, sy, sx + 7.7, sy + 7.7],
                    value: shade_val, font_size: 7.5, align: :center, max_len: 1)
    form.text_field(name: "#{prefix}_exp",
                    rect: [ex, ey, ex + 16.0, ey + 10.5],
                    value: exp_val, font_size: 9.5, align: :center)
  end

  def add_tri_artha(form, prefix, f_x, f_y)
    # F (top), D (middle-right), P (bottom) circles — exact 13.4x13.4 layout in gold.pdf
    coords = [
      ['f', f_x,        f_y],
      ['d', f_x + 14.0, f_y - 7.7],
      ['p', f_x,        f_y - 15.7]
    ]
    coords.each do |kind, cx, cy|
      form.text_field(name: "#{prefix}_artha_#{kind}",
                      rect: [cx + 0.8, cy + 0.8, cx + 12.6, cy + 12.6],
                      font_size: 8, align: :center)
    end
  end

  def add_test_row(form, prefix, baseline_y, left_x, bub_x, right_x)
    # Left tally blank `___`
    form.text_field(name: "#{prefix}_left",
                    rect: [left_x - 0.5, baseline_y - 0.5, left_x + 9.5, baseline_y + 5.8],
                    font_size: 5.5, align: :center)
    # 4 advancement test bubbles (measured center offset: +2.55x, +2.26y)
    cy = baseline_y + 2.26
    4.times do |b|
      cx = (bub_x + 2.55) + (b * STAT_BUBBLE_DX)
      centered_checkbox(form, "#{prefix}_#{b + 1}", cx, cy, 4.8)
    end
    # Right overflow blank `___`
    form.text_field(name: "#{prefix}_right",
                    rect: [right_x - 0.5, baseline_y - 0.5, right_x + 10.5, baseline_y + 5.8],
                    font_size: 5.5, align: :center)
  end

  # ---------------------------------------------------------------------------
  # Page 3+: Traits Reference, Attribute Questions, and any Overflow Skills
  # ---------------------------------------------------------------------------
  def build_reference_pages(pdf, data)
    pdf.start_new_page(layout: :landscape, margin: 36)
    pdf.default_leading = 0

    pdf.column_box([0, pdf.cursor], columns: 3, width: pdf.bounds.width) do
      pdf.font @mediaeval
      pdf.text 'Traits', size: @t1
      pdf.move_down 10

      trait_list = Array(@character['traits']).sort { |a, b| a <=> b }
      trait_list.each do |t|
        name = t[0]
        trait = (data[:traits] && data[:traits][name]) || { 'type' => 'character' }
        render_trait(pdf, name, trait)
      end

      pdf.move_down 10
      pdf.font @mediaeval
      pdf.text 'Attribute Questions', size: @t1
      pdf.move_down 10

      attr_mods = @character['attr_mod_questions'] || {}
      attr_mods.each do |name, questions|
        render_questions(pdf, name, questions)
      end

      overflow_skills = Array(@character['skills'])[26..-1] || []
      unless overflow_skills.empty?
        pdf.move_down 10
        pdf.font @mediaeval
        pdf.text 'Additional Skills', size: @t1
        pdf.move_down 5
        pdf.font @bauerbodoni
        overflow_skills.each do |s|
          pdf.text "#{s[0]} (#{s[1]}#{s[2]})", size: @t2b
          pdf.move_down 3
        end
      end
    end
  end
end
