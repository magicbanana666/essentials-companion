# Region guide: which trainers, items, gifts, static encounters and tutors are on each
# map, and which are still open. The maps are read once and cached. After that it
# picks event pages like the game does, by switches, variables and self switches.
#
#   progress_index.json  what there is per map (written once)
#   progress.json        what's open now + visited maps
#
# If an open page needs a story switch or variable it's "gated". When one opens on a map
# you've already been to, the app tells you to go back.
# Same file for Fire Ash, Infinite Fusion (Kanto + Hoenn) and Uranium. Has to load after the
# companion plugin of the game.
#
# Uranium might run on Ruby 1.8, see DualScreenRebattle.rb.
module DualScreenProgress
  DIR         = (defined?(DualScreenExport::DIR) ? DualScreenExport::DIR : "DualScreen")
  INDEX_FILE  = DIR + "/progress_index.json"
  STATE_FILE  = DIR + "/progress.json"
  CACHE_FILE  = DIR + "/progress_cache.dat"
  VERSION     = 5
  OLD         = !defined?(GameData)      # Uranium: numbered species and items
  TIMES       = " \303\227"             # " x2" with the real multiplication sign
  BUDGET      = 0.006      # seconds of map reading per frame while indexing
  CHECK_EVERY = 45         # frames between progress checks once indexed
  # battle facilities, lotteries and shops can be repeated, so they're nothing "to do"
  SKIP_EVENT  = /gauntlet|mayhem|frontier|lottery|vendor|challenge|tower\s*(npc|battle)|trade/i
  KIND_ORDER  = ["trainer", "static", "gift", "tutor", "giftitem", "item", "hidden"]

  @maps     = nil   # { map_id => { "n", "p", "ev" => [entry...] } }  entry = Hash
  @queue    = nil
  @built    = false
  @frame    = 0
  @last_sig = nil
  @errors   = 0

  module_function

  def log_error(e)
    @errors += 1
    return if @errors > 10
    if defined?(DualScreenExport) && DualScreenExport.respond_to?(:log_error)
      DualScreenExport.log_error(e)
    end
  rescue
  end

  def json(obj)
    DualScreenExport.json(obj)
  end

  def write_file(path, text)
    DualScreenExport.write_file(path, text)
  end

  # GameData in v19+, PB* constants before that
  def pretty(sym)
    sym.to_s.sub(/_\d+$/, "").split("_").map { |w| w.capitalize }.join(" ")
  end

  # Text from an old game has no encoding, so glue it together as bytes
  def glue(*parts)
    OLD ? parts.map { |x| DualScreenExport.bin(x) }.join : parts.join
  end

  # number of a constant in PBItems, PBSpecies... or nil
  def old_id(mod, sym)
    v = mod.const_get(sym.to_s)
    v.is_a?(Integer) ? v : nil
  rescue NameError
    nil
  end

  def item_name(sym)
    return ((id = old_id(PBItems, sym)) ? PBItems.getName(id) : pretty(sym)) if OLD
    (GameData::Item.get(sym.to_sym).name rescue nil) || pretty(sym)
  end

  def species_name(sym)
    s = sym.to_s
    return ((id = old_id(PBSpecies, s)) ? PBSpecies.getName(id) : pretty(s)) if OLD
    (GameData::Species.get(s.to_sym).name rescue nil) ||
      (GameData::Species.get(s.sub(/_\d+$/, "").to_sym).name rescue nil) || pretty(s)
  end

  def move_name(sym)
    return ((id = old_id(PBMoves, sym)) ? PBMoves.getName(id) : pretty(sym)) if OLD
    (GameData::Move.get(sym.to_sym).name rescue nil) || pretty(sym)
  end

  def trainer_type_name(sym)
    return ((id = old_id(PBTrainers, sym)) ? PBTrainers.getName(id) : pretty(sym)) if OLD
    (GameData::TrainerType.get(sym.to_sym).name rescue nil) || pretty(sym)
  end

  # [[name, level], ...]. Bosses also get [types, icon], the app needs those for the
  # "next boss" page and can't look up a fusion by name.
  def trainer_team(type, name, version, full = false)
    return old_team(type, name, version, full) if OLD
    data = (getTrainersDataMode rescue nil) || GameData::Trainer      # Infinite Fusion's modes
    tr = (data.try_get(type.to_sym, name, version) rescue nil)
    tr ||= (data.try_get(type.to_sym, name, 0) rescue nil)
    return nil if !tr
    (tr.pokemon || []).map { |p|
      row = [species_name(p[:species]), p[:level].to_i]
      row += species_extra(p[:species]) if full
      row
    }
  rescue
    nil
  end

  def species_extra(sp)
    x = DualScreenExport
    return [x.species_type_ids(sp).map { |t| x.type_name(t) }, x.species_icon(sp)] if OLD
    d = GameData::Species.get(sp)
    icon = x.respond_to?(:species_icon) ? x.species_icon(d) : GameData::Species.icon_filename(sp)
    [[d.type1, d.type2].compact.uniq.map { |t| t.to_s }, icon]
  rescue
    []
  end

  # trainers.dat: [type, name, items, [[species, level, ...], ...], version]
  def old_team(type, name, version, full)
    id = old_id(PBTrainers, type)
    @trainers ||= load_data("Data/trainers.dat")
    mine = @trainers.select { |t| t[0] == id && DualScreenExport.bin(t[1]) == DualScreenExport.bin(name) }
    tr = mine.find { |t| t[4] == version } || mine.find { |t| t[4] == 0 }
    return nil if !tr
    tr[3].map { |p|
      row = [PBSpecies.getName(p[0]), p[1]]
      row += species_extra(p[0]) if full
      row
    }
  rescue
    nil
  end

  # splits "a, f(b, c), \"d,e\"" into its arguments
  def split_args(str)
    args = []; cur = ""; depth = 0; quote = nil
    str.each_char do |ch|
      if quote
        cur << ch
        quote = nil if ch == quote
      elsif ch == '"' || ch == "'"
        quote = ch; cur << ch
      elsif ch == "(" || ch == "[" || ch == "{"
        depth += 1; cur << ch
      elsif ch == ")" || ch == "]" || ch == "}"
        break if depth == 0
        depth -= 1; cur << ch
      elsif ch == "," && depth == 0
        args << cur.strip; cur = ""
      else
        cur << ch
      end
    end
    args << cur.strip if !cur.strip.empty?
    args
  end

  CONST = '(?:(?:::)?PB\w+::|:)(\w+)'
  BOSS  = /\A(?:LEADER|ELITE|CHAMPION)/i

  # events of these games also give items that were removed, or work them out in a script
  def known_item?(sym)
    return !old_id(PBItems, sym).nil? if OLD
    !(GameData::Item.try_get(sym.to_sym) rescue nil).nil?
  end

  def item_label(sym, qty)
    qty.to_i > 1 ? glue(item_name(sym), TIMES, qty) : item_name(sym)
  end

  # [kind, label, extra] for the first interesting thing in a script, or nil
  def scan_script(s, event_name)
    if (m = s.match(/(?:pbTrainerBattle|pbDoubleTrainerBattle|TrainerBattle\.start)\s*\((.*)/m))
      a = split_args(m[1])
      type = a[0].to_s[/\A#{CONST}/o, 1]
      name = a[1].to_s[/"([^"]*)"/, 1] || a[1].to_s[/'([^']*)'/, 1]
      return nil if !type || !name
      version = (a[4].to_s =~ /\A\d+\z/) ? a[4].to_i : 0
      return ["trainer", glue(trainer_type_name(type), " ", name), trainer_team(type, name, version)]
    end
    if (m = s.match(/(?:pbWildBattle|WildBattle\.start|pbWildBattleCore)\s*\(\s*#{CONST}\s*,\s*(\d+)/o))
      return ["static", glue(species_name(m[1]), " Lv ", m[2]), [m[1].to_s]]
    end
    if (m = s.match(/(?:Pokemon|PokeBattle_Pokemon)\.new\s*\(\s*#{CONST}\s*,\s*(\d+)/o)) ||
       (m = s.match(/pbAddPokemon(?:Silent)?\s*\(\s*#{CONST}\s*,\s*(\d+)/o)) ||
       (m = s.match(/pbAddToParty(?:Silent)?\s*\(\s*#{CONST}\s*,\s*(\d+)/o))
      return ["gift", glue(species_name(m[1]), " Lv ", m[2]), [m[1].to_s]]
    end
    if (m = s.match(/pbGenerateEgg\s*\(\s*#{CONST}/o))
      return ["gift", glue(species_name(m[1]), " Egg"), [m[1].to_s]]
    end
    if (m = s.match(/pbMoveTutorChoose\s*\(\s*#{CONST}/o))
      return ["tutor", glue("Tutor: ", move_name(m[1])), nil]
    end
    if (m = s.match(/pbReceiveItem\s*\(\s*#{CONST}(?:\s*,\s*(\d+))?/o)) && known_item?(m[1])
      return ["giftitem", item_label(m[1], m[2]), [m[1].to_s]]
    end
    if (m = s.match(/pbItemBall\s*\(\s*#{CONST}(?:\s*,\s*(\d+))?/o)) && known_item?(m[1])
      kind = (event_name =~ /hidden/i) ? "hidden" : "item"
      return [kind, item_label(m[1], m[2]), [m[1].to_s]]
    end
    nil
  end

  # same, for a whole event page
  def scan_page(list, event_name)
    finds = []
    buf = nil
    flush = lambda { |b| (f = scan_script(b, event_name)) && finds << f if b }
    (list || []).each do |c|
      case c.code
      when 355 then flush.call(buf); buf = c.parameters[0].to_s.dup
      when 655 then (buf ||= "") << "\n" << c.parameters[0].to_s
      else
        flush.call(buf); buf = nil
        if c.code == 111 && c.parameters[0] == 12
          f = scan_script(c.parameters[1].to_s, event_name)
          finds << f if f
        end
      end
    end
    flush.call(buf)
    finds.min_by { |f| KIND_ORDER.index(f[0]) || 99 }
  end

  # Can this only happen once? Then it sets a self switch, story switch or variable, or
  # erases itself. Shops and tutors don't.
  def one_shot?(ev)
    ev.pages.any? do |pg|
      pg.condition.self_switch_valid ||
        (pg.list || []).any? { |c| c.code == 123 || c.code == 116 || c.code == 121 || c.code == 122 ||
          ((c.code == 355 || c.code == 655) && c.parameters[0].to_s =~ /SelfSwitch|setTempSwitch/) }
    end
  end

  def page_cond(pg)
    c = pg.condition
    [c.switch1_valid ? c.switch1_id : nil,
     c.switch2_valid ? c.switch2_id : nil,
     c.variable_valid ? c.variable_id : nil,
     c.variable_valid ? c.variable_value : nil,
     c.self_switch_valid ? c.self_switch_ch : nil]
  end

  def index_event(ev)
    return nil if ev.name.to_s =~ SKIP_EVENT
    pages = []
    best = nil
    ev.pages.each_with_index do |pg, i|
      f = scan_page(pg.list, ev.name.to_s)
      pages << (page_cond(pg) + [f ? 1 : 0])
      best ||= f
    end
    return nil if !best
    kind = best[0]
    kind = "tutor" if !one_shot?(ev) && kind != "tutor" && kind != "trainer"
    kind = "tutor" if kind == "trainer" && pages.count { |p| p[5] == 1 } > 3   # rematch/facility trainers
    return nil if kind == "tutor" && best[0] != "tutor"                         # repeatable, not a tutor: skip
    e = { "e" => ev.id, "k" => kind, "l" => best[1], "x" => ev.x, "y" => ev.y, "pg" => pages }
    e["team"] = best[2] if kind == "trainer" && best[2]
    if (kind == "static" || kind == "gift") && best[2]
      e["sp"] = best[2][0]
      e["ic"] = species_extra(e["sp"].to_sym)[1] if !OLD && e["sp"] =~ /\AB\d+H\d+\z/   # a fusion
    end
    e["it"] = best[2][0] if (kind == "item" || kind == "hidden" || kind == "giftitem") && best[2]
    e
  end

  # Gym leaders, Elite Four and champions, straight from their events. The badge number is in the
  # same event page as the battle: { "b" => "leader", "n" => badge, "who", "fights" => [{ "l", "team" }] }
  BOSS_CALL = /(?:pb(?:Double)?TrainerBattle|customTrainerBattle|scaledLevelBattle|TrainerBattle\.start)\s*\(/
  def find_bosses(id, ev)
    ev.pages.each do |pg|
      s = page_script(pg.list)
      next if s !~ BOSS_CALL
      badges = s.scan(/badges\s*\[\s*(\d+)\s*\]\s*=\s*true/).flatten.uniq
      fights = []
      s.split(BOSS_CALL)[1..-1].each do |part|
        a = split_args(part)
        # a double battle has a second trainer further on in the same call
        a.each_with_index do |x, i|
          type = x.to_s[/\A#{CONST}\s*\z/o, 1]
          name = a[i + 1].to_s[/\A["']([^"']*)["']/, 1]
          next if !type || !name || type !~ BOSS || fights.any? { |f| f["l"] == name }
          version = (a[i + 4].to_s =~ /\A\d+\z/) ? a[i + 4].to_i : 0
          team = trainer_team(type, name, version, true)
          fights << { "l" => name, "t" => type, "team" => team } if team && !team.empty?
        end
      end
      next if fights.empty?
      kind = fights[0]["t"][BOSS].downcase
      next if kind == "leader" && badges.length != 1      # arenas and rematches
      n = kind == "leader" ? badges[0].to_i : nil
      names = fights.map { |f| f["l"] }.sort
      next if @bosses.any? { |b| b["b"] == kind && b["n"] == n && b["fights"].map { |f| f["l"] }.sort == names }
      @bosses << { "b" => kind, "n" => n, "map" => id, "who" => fights.map { |f| f["l"] }.join(" & "),
                   "fights" => fights.map { |f| { "l" => f["l"], "team" => f["team"] } } }
    end
  end

  # "Missed important": every TM, key item, mega stone and a few rare items, also when
  # it's the prize of a trainer battle (index_event only keeps the battle then).
  RARE_ITEMS = %w[MASTERBALL ABILITYCAPSULE ABILITYPATCH BOTTLECAP GOLDBOTTLECAP LUCKYEGG EXPSHARE EXPALL
                  AMULETCOIN LEFTOVERS]
  DEV_ITEMS  = /\ADEBUG|\ADEMHARDMODE|\ATM00\z/
  IMP_SKIP   = /lottery|vendor|cashier|prize|gauntlet|mayhem/i
  GIVES_ITEM = /(pbReceiveItem|pbItemBall|pbStoreItem)\s*\(?\s*(?:(?:::)?PB\w+::|:)(\w+)/
  BATTLE     = /pbTrainerBattle|pbDoubleTrainerBattle|TrainerBattle\.start/

  # "tm", "key", "mega", "rare" or nil
  def item_cat(sym)
    @item_cats ||= {}
    return @item_cats[sym] if @item_cats.key?(sym)
    @item_cats[sym] = find_item_cat(sym)
  end

  def find_item_cat(sym)
    return nil if sym == "EGG" || sym =~ DEV_ITEMS
    return "rare" if RARE_ITEMS.include?(sym)
    if !OLD
      it = (GameData::Item.try_get(sym.to_sym) rescue nil)
      return nil if !it
      return "tm" if (it.is_machine? rescue false)
      return "key" if (it.is_key_item? rescue false) || it.pocket == 8
      return "mega" if (it.is_mega_stone? rescue false)
      return nil
    end
    id = old_id(PBItems, sym)
    return nil if !id || !$ItemData[id]
    return "tm" if (pbIsMachine?(id) rescue false)
    return "key" if (pbIsKeyItem?(id) rescue false)
    return "mega" if sym =~ /ITE[XY]?\z/ && $ItemData[id][ITEMTYPE] == 12
    nil
  end

  def important_name(sym, cat)
    name = item_name(sym)
    return name if cat != "tm"
    if OLD
      mv = $ItemData[old_id(PBItems, sym)][ITEMMACHINE]
      return mv.to_i > 0 ? glue(name, " ", PBMoves.getName(mv)) : name
    end
    mv = (GameData::Item.get(sym.to_sym).move rescue nil)
    mv ? "#{name} #{move_name(mv)}" : name
  end

  def page_script(list)
    (list || []).map { |c|
      if c.code == 355 || c.code == 655 then c.parameters[0].to_s
      elsif c.code == 111 && c.parameters[0] == 12 then c.parameters[1].to_s
      end
    }.compact.join("\n")
  end

  # one entry per important item this event gives
  def important_event(ev)
    return [] if ev.name.to_s =~ IMP_SKIP
    found = {}
    ev.pages.each_with_index do |pg, i|
      text = page_script(pg.list)
      text.scan(GIVES_ITEM).each do |how, sym|
        cat = item_cat(sym)
        next if !cat
        f = (found[sym] ||= { "cat" => cat, "how" => how, "pages" => [], "vs" => false, "sw" => [], "var" => [] })
        f["pages"] |= [i]
        f["vs"] = true if text =~ BATTLE
        (pg.list || []).each do |c|
          f["sw"]  |= (c.parameters[0]..c.parameters[1]).to_a if c.code == 121
          f["var"] |= (c.parameters[0]..c.parameters[1]).to_a if c.code == 122
        end
      end
    end
    return [] if found.empty?
    once = one_shot?(ev)
    found.map { |sym, f|
      next if !once && f["cat"] != "tm" && f["cat"] != "key"
      kind = f["how"] != "pbItemBall" ? "giftitem" : (ev.name.to_s =~ /hidden/i ? "hidden" : "item")
      e = { "e" => ev.id, "k" => kind, "c" => f["cat"], "l" => important_name(sym, f["cat"]), "it" => sym, "x" => ev.x, "y" => ev.y }
      e["vs"] = 1 if f["vs"]
      e["pg"] = ev.pages.each_with_index.map { |pg, i| page_cond(pg) + [f["pages"].include?(i) ? 1 : 0] }
      e["set"] = [f["sw"], f["var"]]
      e
    }.compact
  end

  # :open, :done, :locked, or :gone when the story moved the event past the item
  def important_status(map_id, e)
    pages = e["pg"]
    last = pages.rindex { |p| p[5] == 1 }
    (pages.length - 1).downto(0) do |i|
      p = pages[i]
      next if !page_ok?(map_id, e["e"], p)
      return :open if p[5] == 1
      return :done if p[4]
      return :locked if i < last
      sw, vars = e["set"]
      return :done if sw.include?(p[0]) || sw.include?(p[1]) || vars.include?(p[2])
      # a self switch page further down is on: it was taken before the story moved on
      return pages.any? { |q| q[4] && $game_self_switches[[map_id, e["e"], q[4]]] } ? :done : :gone
    end
    :locked
  end

  def bag_count(sym)
    id = OLD ? old_id(PBItems, sym) : sym.to_sym
    ($PokemonBag.pbQuantity(id) rescue 0).to_i + ($PokemonGlobal.pcItemStorage.pbQuantity(id) rescue 0).to_i
  end

  def export_important
    open = {}; gone = {}; have = {}
    @maps.each do |id, m|
      (m["im"] || []).each_with_index do |e, i|
        st = important_status(id, e)
        (open[id.to_s] ||= []) << i if st == :open
        (gone[id.to_s] ||= []) << i if st == :gone
        have[e["it"]] = 1 if (st == :open || st == :gone) && !have[e["it"]] && bag_count(e["it"]) > 0
      end
    end
    { "open" => open, "gone" => gone, "have" => have.keys }
  end

  # maps without a position use their parent's, like the town map
  def own_pos(id)
    return (pbGetMetadata(id, MetadataMapPosition) rescue nil) if OLD
    md = (GameData::MapMetadata.try_get(id) rescue nil)
    md ? md.town_map_position : nil
  end

  def map_pos(id, infos, depth = 0)
    return nil if depth > 10 || !infos[id]
    p = own_pos(id)
    return [p[0], p[1], p[2]] if p
    parent = infos[id].parent_id
    parent && parent > 0 ? map_pos(parent, infos, depth + 1) : nil
  end

  def map_name(id, infos)
    (pbGetMapNameFromId(id) rescue nil) || (infos[id] ? infos[id].name : id.to_s)
  end

  # a few maps per frame, then cached
  def cache_key
    [VERSION, (File.size("Data/MapInfos.rxdata") rescue 0), (File.mtime("Data/MapInfos.rxdata").to_i rescue 0),
     (File.size("Data/Scripts.rxdata") rescue 0), (DualScreenExport::GAME_NAME rescue ""),
     (OLD ? "" : (getTrainersDataMode.name rescue ""))]
  end

  def start_build
    @infos = load_data("Data/MapInfos.rxdata") rescue {}
    begin
      c = File.open(CACHE_FILE, "rb") { |f| Marshal.load(f) }
      if c.is_a?(Array) && c[0] == cache_key && c[1].is_a?(Hash)
        @maps = c[1]; @links = c[2] || {}; @bosses = c[3] || []; @ways = c[4] || {}; @built = true; @queue = []
        write_index if !File.exist?(INDEX_FILE)
        return
      end
    rescue
    end
    @maps = {}
    @links = connections
    @connected = {}
    @links.each_key { |k| @connected[k] = true }
    @ways = {}                                 # from map => { to map => [event with its pages] }
    @arrive = {}                               # map => { from map => [[x, y], ...] }
    @rooms = []
    @rooms_done = false
    @bosses = []
    @queue = @infos.keys.sort
    @total = [@queue.length, 1].max
  end

  # map id => ids of the maps you can walk to from there. Games have leftover test maps that sit
  # on a normal place of the town map, this is how the app tells them apart.
  def connections
    out = {}
    list = (load_data("Data/map_connections.dat") rescue nil) || (load_data("Data/connections.dat") rescue nil)
    (list || []).each do |c|
      next if !c.is_a?(Array) || !c[0].is_a?(Integer) || !c[3].is_a?(Integer)
      (out[c[0]] ||= []) << c[3]
      (out[c[3]] ||= []) << c[0]
    end
    out
  rescue
    {}
  end

  # transfer commands with a fixed target map
  def add_links(id, ev)
    to = {}                                    # map => numbers of the pages that go there
    ev.pages.each_with_index do |pg, i|
      pg.list.each { |c| (to[c.parameters[1]] ||= []) << i if c.code == 201 && c.parameters[0] == 0 && c.parameters[1] != id }
    end
    # boats and guards that only let you through later in the story: remember when
    to.each do |t, on|
      pages = ev.pages.each_with_index.map { |pg, i| page_cond(pg) + [on.include?(i) ? 1 : 0] }
      ((@ways[id] ||= {})[t] ||= []) << { "e" => ev.id, "pg" => pages }
    end
    ev.pages.each do |pg|
      pg.list.each do |c|
        next if c.code != 201 || c.parameters[0] != 0
        t = c.parameters[1]
        a = ((@arrive[t] ||= {})[id] ||= [])
        a << [c.parameters[2], c.parameters[3]] if !a.include?([c.parameters[2], c.parameters[3]])
        next if t == id
        l = (@links[id] ||= [])
        l << c.parameters[1] if !l.include?(c.parameters[1])
      end
    end
  end

  # One map can hold several rooms: all Bike Shops of Fire Ash are one map, each with its own door
  # in another city. Marks what you can only walk to from some of those doors: e["v"] = the maps
  # they are in. Nothing is marked when the way isn't clear (water, Cut, a puzzle).
  def mark_rooms(id)
    m = @maps[id]
    from = @arrive[id]
    return if !m || !from || from.keys.length < 2 || @connected[id]
    list = m["ev"] + m["im"]
    return if list.empty?
    map = load_data(sprintf("Data/Map%03d.rxdata", id))
    return if map.width * map.height > 8000     # that's outdoors, and it would stutter
    room = rooms(map)
    w = map.width
    doors = {}                                 # room number => maps you come from
    from.each { |src, l| l.each { |x, y| n = room[y * w + x]; (doors[n] ||= []) << src if n && !(doors[n] || []).include?(src) } }
    # stairs and teleports inside the map itself join two rooms
    map.events.each_value do |ev|
      ev.pages.each { |pg| pg.list.each { |c|
        next if c.code != 201 || c.parameters[0] != 0 || c.parameters[1] != id
        a = near_room(room, map, ev.x, ev.y); b = room[c.parameters[3] * w + c.parameters[2]]
        next if !a || !b || a == b
        all = ((doors[a] || []) + (doors[b] || [])).uniq
        doors[a] = all; doors[b] = all
      } }
    end
    outside = from.keys.reject { |k| k == id }
    list.each do |e|
      n = near_room(room, map, e["x"], e["y"])
      v = ((n && doors[n]) || []).reject { |k| k == id }
      e["v"] = v.sort if !v.empty? && v.length < outside.length
    end
  end

  # number of the walkable area of every square (nil = wall)
  def rooms(map)
    ts = $data_tilesets[map.tileset_id]
    pass = ts.passages; prio = ts.priorities; data = map.data
    w = map.width; h = map.height
    free = Array.new(w * h, false)
    h.times { |y| w.times { |x|
      ok = false
      [2, 1, 0].each { |z|
        t = data[x, y, z].to_i
        next if t == 0
        if pass[t] & 0x0f == 0x0f then ok = false; break end
        ok = true
        break if prio[t] == 0
      }
      free[y * w + x] = ok
    } }
    room = Array.new(w * h)
    n = 0
    (w * h).times do |i|
      next if !free[i] || room[i]
      n += 1
      room[i] = n
      todo = [i]
      while (j = todo.pop)
        x = j % w
        [x > 0 ? j - 1 : -1, x < w - 1 ? j + 1 : -1, j - w, j + w].each { |k|
          next if k < 0 || k >= w * h || !free[k] || room[k]
          room[k] = n
          todo << k
        }
      end
    end
    room
  end

  # room of a square or of the squares around it (item balls, people behind a counter)
  def near_room(room, map, x, y)
    [[0, 0], [0, 1], [0, -1], [1, 0], [-1, 0], [0, 2], [2, 0], [-2, 0]].each do |dx, dy|
      a = x + dx; b = y + dy
      next if a < 0 || b < 0 || a >= map.width || b >= map.height
      n = room[b * map.width + a]
      return n if n
    end
    nil
  end

  # Keep only the ways that can be shut: no event that always takes you there
  def clean_ways
    @ways.each do |id, h|
      h.delete_if { |t, l| (@connected[id] && @connected[t]) || l.any? { |w| w["pg"].all? { |p| p[5] == 1 } && w["pg"][0][0, 5].compact.empty? } }
    end
    @ways.delete_if { |_, h| h.empty? }
  end

  # Only what the story decides. Self switches (talk to someone first) and script switches (door
  # animations) say nothing about whether you can get through.
  def story_ok?(p)
    [p[0], p[1]].each { |i| return false if i && ($data_system.switches[i] rescue nil).to_s !~ /\As:/ && !$game_switches[i] }
    !(p[2] && ($game_variables[p[2]].to_i rescue 0) < p[3].to_i)
  end

  # { from map => [maps you can't get to from there right now] }, for the maps you have been to
  def shut_ways(seen)
    out = {}
    (@ways || {}).each do |id, h|
      next if !seen.include?(id)
      l = h.keys.select { |t| h[t].all? { |w| w["pg"].all? { |p| p[5] != 1 || !story_ok?(p) } } }
      out[id.to_s] = l.sort if !l.empty?
    end
    out
  end

  def build_step
    t0 = Time.now
    while @queue.empty? && (id = @rooms.shift)
      begin
        mark_rooms(id)
      rescue Exception => e
        raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
      end
      return if Time.now - t0 > BUDGET && !@rooms.empty?
    end
    while (id = @queue.shift)
      begin
        map = load_data(sprintf("Data/Map%03d.rxdata", id))
        evs = []; imp = []
        map.events.keys.sort.each do |k|
          add_links(id, map.events[k]) rescue nil
          find_bosses(id, map.events[k]) rescue nil
          e = (index_event(map.events[k]) rescue nil)
          evs << e if e
          imp.concat((important_event(map.events[k]) rescue []))
        end
        @maps[id] = { "n" => map_name(id, @infos), "p" => map_pos(id, @infos), "ev" => evs, "im" => imp } if !evs.empty? || !imp.empty?
      rescue Exception => e
        raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
      end
      break if Time.now - t0 > BUDGET
    end
    @rooms = @maps.keys.sort if @queue.empty? && @rooms.empty? && !@rooms_done
    @rooms_done = true if @queue.empty?
    if @queue.empty? && @rooms.empty?
      clean_ways
      @built = true
      File.open(CACHE_FILE, "wb") { |f| Marshal.dump([cache_key, @maps, @links, @bosses, @ways], f) } rescue nil
      write_index
      @last_sig = nil
    elsif @frame % 60 == 0
      write_file(STATE_FILE, json({ "t" => Time.now.to_f, "building" => ((1 - @queue.length.to_f / @total) * 100).round }))
    end
  end

  def write_index
    out = {}
    @maps.each do |id, m|
      out[id.to_s] = { "n" => m["n"], "p" => m["p"],
        "ev" => m["ev"].map { |e| e.reject { |k, _| k == "pg" } },
        "im" => (m["im"] || []).map { |e| e.reject { |k, _| k == "pg" || k == "set" } } }
    end
    links = {}
    (@links || {}).each { |id, l| links[id.to_s] = l.uniq.sort }
    write_file(INDEX_FILE, json({ "version" => VERSION, "generated" => Time.now.to_i, "maps" => out, "links" => links,
                                "bosses" => @bosses || [] }))
  end

  # which page is active now
  def switch_on?(id)
    name = ($data_system.switches[id] rescue nil).to_s
    if name[/\As:/]
      code = name[2..-1]
      return true if code =~ /\AtsOff\?/
      return false if code =~ /\AtsOn\?/
      return (eval(code) ? true : false) rescue false
    end
    $game_switches[id] ? true : false
  end

  def page_ok?(map_id, ev_id, p)
    return false if p[0] && !switch_on?(p[0])
    return false if p[1] && !switch_on?(p[1])
    return false if p[2] && ($game_variables[p[2]].to_i rescue 0) < p[3].to_i
    return false if p[4] && !$game_self_switches[[map_id, ev_id, p[4]]]
    true
  end

  # :open, :done or :locked
  def status(map_id, e)
    pages = e["pg"]
    (pages.length - 1).downto(0) do |i|
      p = pages[i]
      next if !page_ok?(map_id, e["e"], p)
      return p[5] == 1 ? [:open, (p[0] || p[1] || p[2]) ? true : false] : (p[4] ? [:done, false] : [:locked, false])
    end
    [:locked, false]
  end

  def cond_ids
    @cond_ids ||= begin
      sw = {}; vars = {}
      @maps.each_value { |m| (m["ev"] + (m["im"] || [])).each { |e| e["pg"].each { |p| sw[p[0]] = 1 if p[0]; sw[p[1]] = 1 if p[1]; vars[p[2]] = 1 if p[2] } } }
      (@ways || {}).each_value { |h| h.each_value { |l| l.each { |w| w["pg"].each { |p| sw[p[0]] = 1 if p[0]; sw[p[1]] = 1 if p[1]; vars[p[2]] = 1 if p[2] } } } }
      [sw.keys.sort, vars.keys.sort]
    end
  end

  def visited
    v = ($PokemonGlobal.visitedMaps rescue nil) || {}
    return v.each_index.select { |i| v[i] } if v.is_a?(Array)    # v19: array indexed by map id
    v.keys.select { |k| v[k] }.map { |k| k.to_i }.sort
  end

  def signature
    sw, vars = cond_ids
    ss = ($game_self_switches.instance_variable_get(:@data) rescue nil)
    [sw.map { |i| $game_switches[i] ? 1 : 0 }, vars.map { |i| $game_variables[i] }, ss ? ss.hash : 0,
     ($PokemonGlobal.visitedMaps.count { |x| x } rescue 0), $game_map.map_id,
     ($PokemonBag.pockets.map { |x| x ? x.length : 0 } rescue 0)].hash
  end

  def export
    open = {}; gated = {}; locked = {}; done = 0
    @maps.each do |id, m|
      m["ev"].each do |e|
        st, g = status(id, e)
        case st
        when :open
          (open[id.to_s] ||= []) << e["e"]
          (gated[id.to_s] ||= []) << e["e"] if g
        when :locked then (locked[id.to_s] ||= []) << e["e"]
        else done += 1
        end
      end
    end
    write_file(STATE_FILE, json({
      "t" => Time.now.to_f, "version" => VERSION, "map" => $game_map.map_id,
      "save" => (($Trainer.name.to_s + "-" + ($Trainer.id rescue $Trainer.public_ID rescue 0).to_s) rescue ""),
      "visited" => visited, "open" => open, "gated" => gated, "locked" => locked, "done" => done,
      "shut" => shut_ways(visited), "imp" => export_important
    }))
  end

  def update
    return if !$game_map || !$game_player || !$Trainer
    @frame += 1
    start_build if !@queue
    if !@built
      build_step
      return
    end
    return if @frame % CHECK_EVERY != 0
    sig = signature
    return if sig == @last_sig
    @last_sig = sig
    export
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
    @built = true if !@maps.nil? && @errors > 5   # give up building, export what there is
    @last_sig = sig rescue nil
  end

  def force
    @last_sig = nil
  end
end

class Scene_Map
  alias __dsprogress_update update unless method_defined?(:__dsprogress_update)
  def update
    __dsprogress_update
    DualScreenProgress.update if !defined?(DualScreenExport.idle?) || DualScreenExport.idle?
  end
end

begin
  Events.onMapChange += proc { |_sender, _e| DualScreenProgress.force }
rescue
end
