#===============================================================================
# Dual Screen Progress (Essentials Companion: region guide)
# Knows, for every map, which trainers, items, gifts, static encounters and
# move tutors there are (read once from the map files, then cached), and tells
# the companion which of them are still open right now, judged the same way the
# game picks an event page: switches, variables and self switches.
#
#   DualScreen/progress_index.json  what exists per map (written once)
#   DualScreen/progress.json        what is open now + visited maps (on change)
#
# An event whose open page needs a story switch or variable is "gated": when it
# opens on a map you have already been to, the companion tells you to go back.
# Written for Fire Ash (Essentials v19) but uses only RMXP data and has
# fallbacks for older Essentials, so it can be dropped into other games.
# Everything is wrapped in rescue blocks: a failure here never stops the game.
#===============================================================================
module DualScreenProgress
  DIR         = (defined?(DualScreenExport::DIR) ? DualScreenExport::DIR : "DualScreen")
  INDEX_FILE  = DIR + "/progress_index.json"
  STATE_FILE  = DIR + "/progress.json"
  CACHE_FILE  = DIR + "/progress_cache.dat"
  VERSION     = 1
  BUDGET      = 0.006      # seconds of map reading per frame while indexing
  CHECK_EVERY = 45         # frames between progress checks once indexed
  # Battle facilities, lotteries and shops: repeatable, not something "to do"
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

  #-----------------------------------------------------------------------------
  # Names (GameData in v19+, PB* constants in older Essentials, symbol as last resort)
  #-----------------------------------------------------------------------------
  def pretty(sym)
    sym.to_s.sub(/_\d+$/, "").split("_").map { |w| w.capitalize }.join(" ")
  end

  def item_name(sym)
    (GameData::Item.get(sym.to_sym).name rescue nil) ||
      (PBItems.getName(getConst(PBItems, sym.to_sym)) rescue nil) || pretty(sym)
  end

  def species_name(sym)
    s = sym.to_s
    (GameData::Species.get(s.to_sym).name rescue nil) ||
      (GameData::Species.get(s.sub(/_\d+$/, "").to_sym).name rescue nil) ||
      (PBSpecies.getName(getConst(PBSpecies, s.sub(/_\d+$/, "").to_sym)) rescue nil) || pretty(s)
  end

  def move_name(sym)
    (GameData::Move.get(sym.to_sym).name rescue nil) ||
      (PBMoves.getName(getConst(PBMoves, sym.to_sym)) rescue nil) || pretty(sym)
  end

  def trainer_type_name(sym)
    (GameData::TrainerType.get(sym.to_sym).name rescue nil) ||
      (PBTrainers.getName(getConst(PBTrainers, sym.to_sym)) rescue nil) || pretty(sym)
  end

  def trainer_team(type, name, version)
    tr = (GameData::Trainer.try_get(type.to_sym, name, version) rescue nil)
    tr ||= (GameData::Trainer.try_get(type.to_sym, name, 0) rescue nil)
    return nil if !tr
    (tr.pokemon || []).map { |p| [species_name(p[:species]), p[:level].to_i] }
  rescue
    nil
  end

  #-----------------------------------------------------------------------------
  # Script parsing
  #-----------------------------------------------------------------------------
  # Splits "a, f(b, c), \"d,e\"" into top-level arguments.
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

  CONST = '(?:PB\w+::|:)(\w+)'

  # Returns [kind, label, extra] for the first thing of interest in a script, or nil.
  def scan_script(s, event_name)
    if (m = s.match(/(?:pbTrainerBattle|pbDoubleTrainerBattle|TrainerBattle\.start)\s*\((.*)/m))
      a = split_args(m[1])
      type = a[0].to_s[/\A#{CONST}/o, 1]
      name = a[1].to_s[/"([^"]*)"/, 1] || a[1].to_s[/'([^']*)'/, 1]
      return nil if !type || !name
      version = (a[4].to_s =~ /\A\d+\z/) ? a[4].to_i : 0
      return ["trainer", trainer_type_name(type) + " " + name, trainer_team(type, name, version)]
    end
    if (m = s.match(/(?:pbWildBattle|WildBattle\.start|pbWildBattleCore)\s*\(\s*#{CONST}\s*,\s*(\d+)/o))
      return ["static", "#{species_name(m[1])} Lv #{m[2]}", [m[1].to_s]]
    end
    if (m = s.match(/(?:Pokemon|PokeBattle_Pokemon)\.new\s*\(\s*#{CONST}\s*,\s*(\d+)/o)) ||
       (m = s.match(/pbAddPokemon(?:Silent)?\s*\(\s*#{CONST}\s*,\s*(\d+)/o)) ||
       (m = s.match(/pbAddToParty(?:Silent)?\s*\(\s*#{CONST}\s*,\s*(\d+)/o))
      return ["gift", "#{species_name(m[1])} Lv #{m[2]}", [m[1].to_s]]
    end
    if (m = s.match(/pbGenerateEgg\s*\(\s*#{CONST}/o))
      return ["gift", "#{species_name(m[1])} Egg", [m[1].to_s]]
    end
    if (m = s.match(/pbMoveTutorChoose\s*\(\s*#{CONST}/o))
      return ["tutor", "Tutor: " + move_name(m[1]), nil]
    end
    if (m = s.match(/pbReceiveItem\s*\(\s*#{CONST}(?:\s*,\s*(\d+))?/o))
      return ["giftitem", item_name(m[1]) + (m[2] && m[2].to_i > 1 ? " ×#{m[2]}" : ""), [m[1].to_s]]
    end
    if (m = s.match(/pbItemBall\s*\(\s*#{CONST}(?:\s*,\s*(\d+))?/o))
      kind = (event_name =~ /hidden/i) ? "hidden" : "item"
      return [kind, item_name(m[1]) + (m[2] && m[2].to_i > 1 ? " ×#{m[2]}" : ""), [m[1].to_s]]
    end
    nil
  end

  # The best find on one event page: [kind, label, extra] or nil.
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

  # Something that can only happen once (uses a self switch, a story switch or
  # variable, or erases itself). Shops, tutors and the like do none of these.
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
    e["sp"] = best[2][0] if (kind == "static" || kind == "gift") && best[2]
    e["it"] = best[2][0] if (kind == "item" || kind == "hidden" || kind == "giftitem") && best[2]
    e
  end

  #-----------------------------------------------------------------------------
  # Map positions (inherit from the parent map like the town map does)
  #-----------------------------------------------------------------------------
  def own_pos(id)
    md = (GameData::MapMetadata.try_get(id) rescue nil)
    return md.town_map_position if md && md.town_map_position
    p = (pbGetMetadata(id, MetadataMapPosition) rescue nil)
    p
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

  #-----------------------------------------------------------------------------
  # Index building: a few maps per frame, then cached
  #-----------------------------------------------------------------------------
  def cache_key
    [VERSION, (File.size("Data/MapInfos.rxdata") rescue 0), (File.mtime("Data/MapInfos.rxdata").to_i rescue 0),
     (File.size("Data/Scripts.rxdata") rescue 0), (System.game_title rescue "")]
  end

  def start_build
    @infos = load_data("Data/MapInfos.rxdata") rescue {}
    begin
      c = File.open(CACHE_FILE, "rb") { |f| Marshal.load(f) }
      if c.is_a?(Array) && c[0] == cache_key && c[1].is_a?(Hash)
        @maps = c[1]; @built = true; @queue = []
        write_index if !File.exist?(INDEX_FILE)
        return
      end
    rescue
    end
    @maps = {}
    @queue = @infos.keys.sort
    @total = [@queue.length, 1].max
  end

  def build_step
    t0 = Time.now
    while (id = @queue.shift)
      begin
        map = load_data(sprintf("Data/Map%03d.rxdata", id))
        evs = []
        map.events.keys.sort.each do |k|
          e = (index_event(map.events[k]) rescue nil)
          evs << e if e
        end
        @maps[id] = { "n" => map_name(id, @infos), "p" => map_pos(id, @infos), "ev" => evs } if !evs.empty?
      rescue Exception => e
        raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
      end
      break if Time.now - t0 > BUDGET
    end
    if @queue.empty?
      @built = true
      File.open(CACHE_FILE, "wb") { |f| Marshal.dump([cache_key, @maps], f) } rescue nil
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
        "ev" => m["ev"].map { |e| e.reject { |k, _| k == "pg" } } }
    end
    write_file(INDEX_FILE, json({ "version" => VERSION, "generated" => Time.now.to_i, "maps" => out }))
  end

  #-----------------------------------------------------------------------------
  # Live state: which page would be active now
  #-----------------------------------------------------------------------------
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
      @maps.each_value { |m| m["ev"].each { |e| e["pg"].each { |p| sw[p[0]] = 1 if p[0]; sw[p[1]] = 1 if p[1]; vars[p[2]] = 1 if p[2] } } }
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
     ($PokemonGlobal.visitedMaps.count { |x| x } rescue 0), $game_map.map_id].hash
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
      "visited" => visited, "open" => open, "gated" => gated, "locked" => locked, "done" => done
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
