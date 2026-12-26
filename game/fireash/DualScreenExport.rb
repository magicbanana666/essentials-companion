# Writes what's going on in the game to DualScreen/state.json, and the maps and
# encounters to static.json, for the app on the second screen.
# Errors go to error.txt so the game keeps running.
module DualScreenExport
  # set by the PC launcher to keep these files out of the OneDrive folder,
  # not set in JoiPlay
  DIR          = ((d = ENV["FIREASH_DS_DIR"].to_s.strip).empty? ? "DualScreen" : d.tr("\\", "/")) rescue "DualScreen"
  STATE_FILE   = DIR + "/state.json"
  STATIC_FILE  = DIR + "/static.json"
  ERROR_FILE   = DIR + "/error.txt"
  CHECK_FRAMES = 15            # how often (in frames) to look for changes

  @frame        = 0
  @last_sig     = nil
  @static_done  = false
  @errors       = 0

  module_function

  # small JSON writer, mkxp has none
  def json(obj)
    case obj
    when nil then "null"
    when true then "true"
    when false then "false"
    when Integer then obj.to_s
    when Float then (obj.finite? ? obj.round(3).to_s : "0")
    when Symbol then json_str(obj.to_s)
    when String then json_str(obj)
    when Array then "[" + obj.map { |v| json(v) }.join(",") + "]"
    when Hash then "{" + obj.map { |k, v| json_str(k.to_s) + ":" + json(v) }.join(",") + "}"
    else json_str(obj.to_s)
    end
  end

  def json_str(s)
    s = s.to_s.dup
    s.force_encoding("UTF-8") rescue nil
    out = s.gsub(/[\\"\u0000-\u001f]/) do |c|
      case c
      when "\\" then "\\\\"
      when "\"" then "\\\""
      when "\n" then "\\n"
      when "\r" then "\\r"
      when "\t" then "\\t"
      else format("\\u%04x", c.ord)
      end
    end
    "\"" + out + "\""
  end

  def write_file(path, text)
    Dir.mkdir(DIR) rescue nil
    tmp = path + ".tmp"
    File.open(tmp, "wb") { |f| f.write(text) }
    begin
      File.delete(path) if File.exist?(path)
      File.rename(tmp, path)
    rescue
      File.open(path, "wb") { |f| f.write(text) }
    end
  end

  def log_error(e)
    @errors += 1
    return if @errors > 20
    Dir.mkdir(DIR) rescue nil
    File.open(ERROR_FILE, "ab") do |f|
      f.write("[#{Time.now}] #{e.class}: #{e.message}\n#{(e.backtrace || [])[0, 6].join("\n")}\n\n")
    end
  rescue
  end

  def species_info(sp)
    data = GameData::Species.get(sp)
    icon = GameData::Species.icon_filename(data.species, data.form) rescue nil
    return {
      "id"    => data.id.to_s,
      "base"  => data.species.to_s,
      "form"  => data.form,
      "name"  => data.name,
      "fname" => (data.form_name rescue nil),
      "num"   => (data.id_number rescue 0),
      "types" => [data.type1, data.type2].compact.uniq.map { |t| t.to_s },
      "icon"  => icon
    }
  end

  def encounter_table(types_hash)
    ret = {}
    types_hash.each do |type, list|
      next if !list || list.empty?
      agg = {}
      order = []
      total = 0
      list.each do |slot|
        prob, sp, minl, maxl = slot
        maxl ||= minl
        total += prob
        key = sp.to_s
        if !agg[key]
          agg[key] = { "sp" => key, "chance" => 0, "min" => minl, "max" => maxl }
          order.push(key)
        end
        agg[key]["chance"] += prob
        agg[key]["min"] = minl if minl < agg[key]["min"]
        agg[key]["max"] = maxl if maxl > agg[key]["max"]
      end
      rows = order.map { |k| agg[k] }
      rows.each { |r| r["chance"] = (total > 0) ? (r["chance"] * 100.0 / total).round : 0 }
      ret[type.to_s] = rows.sort_by { |r| -r["chance"] }
    end
    ret
  end

  def town_map_pos(map_id)
    md = GameData::MapMetadata.try_get(map_id) rescue nil
    return nil if !md || !md.town_map_position
    pos = md.town_map_position
    x = pos[1]; y = pos[2]
    if map_id == $game_map.map_id
      size = md.town_map_size
      if size && size[0] && size[0] > 0
        sqw = size[0]
        sqh = (size[1].length * 1.0 / size[0]).ceil
        x += ($game_player.x * sqw / $game_map.width).floor if sqw > 1
        y += ($game_player.y * sqh / $game_map.height).floor if sqh > 1
      end
    end
    { "region" => pos[0], "x" => x, "y" => y }
  end

  # maps and encounters, once per session
  def export_static
    regions = []
    (pbLoadTownMapData || []).each_with_index do |r, i|
      next regions.push(nil) if !r
      rname = pbGetMessage(MessageTypes::RegionNames, i) rescue nil
      rname = r[0] if nil_or_empty?(rname)
      points = (r[2] || []).map do |p|
        pname = (pbGetMessageFromHash(MessageTypes::PlaceNames, p[2]) rescue nil) || p[2]
        poi   = (p[3] && !p[3].to_s.empty?) ? ((pbGetMessageFromHash(MessageTypes::PlaceDescriptions, p[3]) rescue nil) || p[3]) : nil
        { "x" => p[0], "y" => p[1], "name" => pname, "poi" => poi, "switch" => p[7] }
      end
      regions.push({ "name" => rname, "image" => "Graphics/Pictures/" + r[1].to_s, "points" => points })
    end
    maps = {}
    GameData::MapMetadata.each do |md|
      next if !md.town_map_position
      maps[md.id.to_s] = {
        "name" => (pbGetMapNameFromId(md.id) rescue md.id.to_s),
        "pos"  => md.town_map_position,
        "size" => md.town_map_size
      }
    end
    version = ($PokemonGlobal.encounter_version rescue 0) || 0
    encounters = {}
    species = {}
    GameData::Encounter.each_of_version(version) do |enc|
      tbl = encounter_table(enc.types)
      next if tbl.empty?
      encounters[enc.map.to_s] = {
        "name"  => (pbGetMapNameFromId(enc.map) rescue enc.map.to_s),
        "types" => tbl
      }
      maps[enc.map.to_s] ||= { "name" => encounters[enc.map.to_s]["name"], "pos" => nil, "size" => nil }
      tbl.each_value { |rows| rows.each { |r| species[r["sp"]] ||= (species_info(r["sp"]) rescue { "id" => r["sp"], "name" => r["sp"] }) } }
    end
    player_icon = (GameData::TrainerType.player_map_icon_filename($Trainer.trainer_type) rescue nil)
    write_file(STATIC_FILE, json({
      "version"     => 1,
      "game"        => (System.game_title rescue "Fire Ash"),
      "square"      => 16,
      "regions"     => regions,
      "maps"        => maps,
      "encounters"  => encounters,
      "species"     => species,
      "player_icon" => player_icon,
      "generated"   => Time.now.to_i
    }))
    @static_done = true
  end

  def active_types
    enc = $PokemonEncounters
    return [] if !enc
    time = pbGetTimeNow
    [:Land, :Cave, :Water].map { |b| enc.find_valid_encounter_type_for_time(b, time) rescue nil }.compact.map(&:to_s)
  end

  CATEGORIES = ["Physical", "Special", "Status"]

  def move_info(m, pp = nil, total = nil)
    data = GameData::Move.get(m.id) rescue nil
    {
      "name"  => (m.name rescue m.id.to_s),
      "type"  => (m.type.to_s rescue ""),
      "cat"   => (CATEGORIES[(data ? data.category : m.category)] rescue ""),
      "power" => (data ? data.base_damage : 0),
      "acc"   => (data ? data.accuracy : 0),
      "pp"    => (pp || m.pp rescue 0),
      "maxpp" => (total || m.total_pp rescue 0),
      "desc"  => (data ? data.description : "")
    }
  end

  def item_name(id)
    return nil if !id
    GameData::Item.get(id).name rescue id.to_s
  end

  def bag_info
    bag = $PokemonBag
    return [] if !bag
    names = PokemonBag.pocketNames rescue []
    out = []
    (bag.pockets || []).each_with_index do |pocket, i|
      next if i == 0 || !pocket
      items = pocket.map do |slot|
        id, qty = slot
        { "name" => item_name(id), "qty" => qty, "icon" => (GameData::Item.icon_filename(id) rescue nil), "id" => id.to_s }
      end
      out.push({ "name" => names[i] || "Pocket #{i}", "items" => items })
    end
    out
  end

  def type_chart(types)
    weak = {}; resist = {}; immune = []
    GameData::Type.each do |t|
      next if (t.pseudo_type rescue false)
      v = Effectiveness.calculate(t.id, *types[0, 3]) rescue next
      mult = v / Effectiveness::NORMAL_EFFECTIVE.to_f
      if mult == 0 then immune.push(t.id.to_s)
      elsif mult > 1 then weak[t.id.to_s] = mult
      elsif mult < 1 then resist[t.id.to_s] = mult
      end
    end
    { "weak" => weak, "resist" => resist, "immune" => immune }
  end

  def battle_info(battle)
    return nil if !battle
    battlers = battle.instance_variable_get(:@battlers) || []
    foes = []; mine = []
    battlers.each do |b|
      next if !b || (b.fainted? rescue true)
      types = (b.pbTypes(true) rescue [b.type1, b.type2]).compact.uniq
      sp = (b.displaySpecies rescue b.species)
      entry = {
        "index"  => b.index,
        "sp"     => (sp.to_s rescue nil),
        "name"   => (b.name rescue sp.to_s),
        "level"  => b.level,
        "hp"     => b.hp,
        "totalhp"=> (b.totalhp rescue 1),
        "status" => (b.status ? b.status.to_s : "NONE"),
        "types"  => types.map(&:to_s),
        "icon"   => (GameData::Species.icon_filename(sp, (b.displayForm rescue b.form), 0, (b.shiny? rescue false)) rescue nil),
        "owned"  => (($Trainer.pokedex.owned?(sp)) rescue false)
      }
      if b.opposes?
        entry["chart"] = type_chart(types)
        foes.push(entry)
      else
        entry["moves"] = (b.moves || []).map do |m|
          mi = move_info(m, m.pp, (m.total_pp rescue nil))
          mi["vs"] = {}
          battlers.each do |f|
            next if !f || !f.opposes? || (f.fainted? rescue true)
            ftypes = (f.pbTypes(true) rescue [f.type1, f.type2]).compact.uniq
            mt = (m.pbCalcType(b) rescue m.type)
            v = Effectiveness.calculate(mt, *ftypes[0, 3]) rescue nil
            mi["vs"][f.index.to_s] = v ? (v / Effectiveness::NORMAL_EFFECTIVE.to_f) : 1
          end
          mi
        end
        mine.push(entry)
      end
    end
    ret = { "wild" => (battle.wildBattle? rescue false), "foes" => foes, "mine" => mine }
    (DualScreenBattle.enrich(battle, ret) if defined?(DualScreenBattle)) rescue nil
    ret
  end

  def party_info
    ($Trainer.party || []).map { |pkmn| mon_info(pkmn) }
  end

  # all the info about one Pokémon (party and PC)
  def mon_info(pkmn)
    {
      "moves"   => (pkmn.moves || []).map { |m| move_info(m) },
      "ability" => (pkmn.ability ? pkmn.ability.name : nil rescue nil),
      "nature"  => (pkmn.nature ? pkmn.nature.name : nil rescue nil),
      "stats"   => ([pkmn.totalhp, pkmn.attack, pkmn.defense, pkmn.spatk, pkmn.spdef, pkmn.speed] rescue []),
      "exp"     => (begin
                      gr = GameData::GrowthRate.get(pkmn.growth_rate)
                      lo = gr.minimum_exp_for_level(pkmn.level)
                      hi = gr.minimum_exp_for_level([pkmn.level + 1, GameData::GrowthRate.max_level].min)
                      hi > lo ? ((pkmn.exp - lo) * 100.0 / (hi - lo)).round : 100
                    rescue
                      nil
                    end),
      "name"    => pkmn.name,
      "species" => (GameData::Species.get(pkmn.species).name rescue pkmn.species.to_s),
      "level"   => pkmn.level,
      "hp"      => pkmn.hp,
      "totalhp" => pkmn.totalhp,
      "status"  => (pkmn.status ? pkmn.status.to_s : "NONE"),
      "shiny"   => (pkmn.shiny? rescue false),
      "egg"     => (pkmn.egg? rescue false),
      "item"    => (pkmn.item ? (GameData::Item.get(pkmn.item).name rescue pkmn.item.to_s) : nil),
      "types"   => ([pkmn.type1, pkmn.type2].compact.uniq.map(&:to_s) rescue []),
      "icon"    => (GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil),
      "evo"     => (evo_info(pkmn) rescue []),
      "pid"     => (pkmn.personalID rescue nil),
      "everstone" => (pkmn.hasItem?(:EVERSTONE) rescue false)
    }
  end

  # How it can evolve and whether it can right now. Only runs the checks that don't
  # change anything (level-up, items). Trades and events are just described.
  def evo_info(pkmn)
    return [] if !pkmn || pkmn.egg? || (pkmn.shadowPokemon? rescue false)
    ret = []
    pkmn.species_data.get_evolutions(true).each do |to, method, param, prevo|
      next if prevo
      ev = (GameData::Evolution.get(method) rescue nil)
      ptype = ev ? ev.parameter : nil
      h = {
        "to"     => (GameData::Species.get(to).name rescue to.to_s),
        "icon"   => (GameData::Species.icon_filename(to) rescue nil),
        "owned"  => ($Trainer.owned?(to) rescue false),
        "method" => method.to_s,
        "min"    => (ev ? ev.minimum_level : 0)
      }
      case ptype
      when :Item
        h["param"] = (GameData::Item.get(param).name rescue param.to_s)
        h["item_id"] = param.to_s
        h["item_icon"] = (GameData::Item.icon_filename(param) rescue nil)
        h["have"] = ($PokemonBag.pbHasItem?(param) rescue false)
      when :Move    then h["param"] = (GameData::Move.get(param).name rescue param.to_s)
      when :Type    then h["param"] = (GameData::Type.get(param).name rescue param.to_s)
      when :Species then h["param"] = (GameData::Species.get(param).name rescue param.to_s)
      else
        if method == :Location
          h["param"] = (pbGetMapNameFromId(param) rescue param.to_s)
        elsif method == :Region
          h["param"] = (pbGetMessage(MessageTypes::RegionNames, param) rescue nil) || param.to_s
        else
          h["param"] = param
        end
      end
      if ev && ev.level_up_proc
        h["when"]  = "levelup"
        h["ready"] = !!(ev.call_level_up(pkmn, param) rescue false)
      elsif ev && ev.use_item_proc
        h["when"]  = "item"
        h["ready"] = !!(ev.call_use_item(pkmn, param, ptype == :Item ? param : nil) rescue false)
      elsif ev && ev.on_trade_proc  then h["when"] = "trade"
      elsif ev && ev.on_battle_proc then h["when"] = "battle"
      elsif ev && ev.in_event_proc  then h["when"] = "event"
      end
      if method.to_s.start_with?("Happiness") || method == :MaxHappiness || method == :ItemHappiness || method == :HoldItemHappiness
        h["happiness"] = (pkmn.happiness rescue nil)
      end
      ret.push(h)
    end
    ret
  end

  def dex_lists
    seen = []; owned = []
    dex = $Trainer.pokedex
    GameData::Species.each do |sp|
      next if sp.form != 0
      s = sp.species
      owned.push(s.to_s) if dex.owned?(s)
      seen.push(s.to_s) if dex.seen?(s)
    end
    [seen, owned]
  end

  def signature
    p = $game_player
    party = ($Trainer.party || []).map { |k| [k.species, k.level, k.hp, k.status, k.egg?, k.item, k.exp, (k.moves || []).map { |m| [m.id, m.pp] }] }
    bag = ($PokemonBag.pockets.hash rescue 0)
    dex = $Trainer.pokedex
    [ $game_map.map_id, p.x, p.y, ($PokemonGlobal.surfing rescue false), party,
      (dex.seen_count rescue 0), (dex.owned_count rescue 0), active_types,
      ($Trainer.badges.hash rescue 0), ($Trainer.money rescue 0), bag,
      ($PokemonGlobal.repel rescue 0) ].hash
  end

  def export_state(battle = nil)
    seen, owned = dex_lists
    map_id = $game_map.map_id
    write_file(STATE_FILE, json({
      "t"        => Time.now.to_f,
      "battle"   => battle_info(battle),
      "rebattle" => (defined?(DualScreenRebattle) ? DualScreenRebattle.state : nil),
      "bag_use"  => (defined?(DualScreenItems) ? DualScreenItems.state : nil),
      "bag"      => bag_info,
      "map"      => {
        "id"   => map_id,
        "name" => (pbGetMapNameFromId(map_id) rescue $game_map.name),
        "pos"  => town_map_pos(map_id),
        "x"    => $game_player.x, "y" => $game_player.y,
        "w"    => $game_map.width, "h" => $game_map.height
      },
      "surfing"  => ($PokemonGlobal.surfing rescue false),
      "active"   => active_types,
      "night"    => (PBDayNight.isNight? rescue false),
      "party"    => party_info,
      "seen"     => seen,
      "owned"    => owned,
      "player"   => player_info
    }))
  end

  # for the Home tab. playtime is in seconds, repel is the number of steps left
  def player_info
    {
      "name"   => $Trainer.name,
      "badges" => ($Trainer.badge_count rescue 0),
      "badge_list" => (($Trainer.badges || []).map { |b| b ? true : false } rescue []),
      "money"  => ($Trainer.money rescue 0),
      "region" => (pbGetCurrentRegion rescue 0),
      "playtime" => ((Graphics.frame_count / Graphics.frame_rate).to_i rescue nil),
      "repel"  => (($PokemonGlobal.repel || 0).to_i rescue 0)
    }
  end

  # Frames the player has been standing still. Writing files is slow on Android and
  # makes the game stutter, so only do it after standing still for a bit. The single
  # frame between two steps doesn't count.
  IDLE_FRAMES = 8
  @still = 0

  def track_idle
    p = $game_player
    moving = p && (p.moving? || (p.jumping? rescue false) || ($game_temp.player_transferring rescue false))
    @still = moving ? 0 : @still + 1
    @idle_fc = Graphics.frame_count
  end

  # battles and menus have their own loop, so the map isn't updated then
  def idle?
    @still >= IDLE_FRAMES || Graphics.frame_count - (@idle_fc || 0) > 3
  end

  def update
    return if !$game_map || !$game_player || !$Trainer
    @frame += 1
    return if @frame % CHECK_FRAMES != 0
    return if !idle? # no disk I/O while walking (stutter fix)
    export_static if !@static_done
    sig = signature
    return if sig == @last_sig
    @last_sig = sig
    export_state
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
    @last_sig = sig rescue nil
  end

  def force
    @last_sig = nil
  end

  def battle_update(battle)
    return if !$Trainer
    export_state(battle)
    @last_sig = nil
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end
end

# Plugins load after Scripts.rxdata, and some (ZUD, the v19.1 hotfixes) redefine
# methods we hook, which would throw a normal alias away. So hooks go through here
# and get installed again after runPlugins.
module DualScreenHooks
  @hooks = []        # [class name, method, body]
  @installed = {}    # [class name, method] => UnboundMethod of our wrapper
  @n = 0

  # the block gets (object, original method name, args, block)
  def self.register(klass_name, meth, &body)
    @hooks.push([klass_name, meth, body])
    install
  end

  def self.install
    @hooks.each do |klass_name, meth, body|
      begin
        name = klass_name.sub(/\.self\z/, "")
        klass = Object.const_get(name) rescue next
        klass = klass.singleton_class if name != klass_name   # "Klass.self" = class method
        next if !klass.method_defined?(meth) && !klass.private_method_defined?(meth)
        key = [klass_name, meth]
        next if @installed[key] && klass.instance_method(meth) == @installed[key]
        @n += 1
        orig = :"__dshook_#{meth}_#{@n}"
        klass.send(:alias_method, orig, meth)
        klass.send(:define_method, meth) { |*args, &blk| body.call(self, orig, args, blk) }
        @installed[key] = klass.instance_method(meth)
      rescue Exception => e
        raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
        DualScreenExport.log_error(e)
      end
    end
  end
end

# Icon paths don't change, but looking one up takes several file checks. With full
# boxes that was so slow on Android that the game hung and missed button presses.
module DualScreenIconCache
  @cache = {}
  def self.get(key)
    return @cache[key] if @cache.has_key?(key)
    @cache[key] = yield
  end
end
["GameData::Species", "GameData::Item"].each do |k|
  DualScreenHooks.register(k + ".self", :icon_filename) do |obj, orig, args, blk|
    DualScreenIconCache.get([k, args]) { obj.send(orig, *args, &blk) }
  end
end

module PluginManager
  class << self
    if method_defined?(:runPlugins) && !method_defined?(:__dshook_runPlugins)
      alias __dshook_runPlugins runPlugins
      def runPlugins(*args, &blk)
        ret = __dshook_runPlugins(*args, &blk)
        DualScreenHooks.install
        ret
      end
    end
  end
end

# export every round and when the battle ends
DualScreenHooks.register("PokeBattle_Battle", :pbCommandPhase) do |battle, orig, args, blk|
  DualScreenExport.battle_update(battle)
  battle.send(orig, *args, &blk)
end

DualScreenHooks.register("PokeBattle_Battle", :pbEndOfBattle) do |battle, orig, args, blk|
  ret = battle.send(orig, *args, &blk)
  # write "no battle" right away, otherwise the app keeps showing the old battle until
  # the player stands still
  DualScreenExport.battle_update(nil)
  ret
end

class Scene_Map
  alias __dualscreen_update update unless method_defined?(:__dualscreen_update)
  def update
    __dualscreen_update
    DualScreenExport.track_idle
    DualScreenExport.update
  end
end

Events.onMapChange += proc { |_sender, _e| DualScreenExport.force }

# alive.txt is refreshed every 2 seconds so the app knows Fire Ash is running and not
# another JoiPlay game (it allows 4 s). Skipped while walking, the app is already up
# then and the write would stutter.
module DualScreenExport
  @alive_at = 0.0
  def self.heartbeat
    now = Time.now.to_f
    return if now - @alive_at < 2.0
    return if $scene.is_a?(Scene_Map) && !idle?
    @alive_at = now
    File.open(DIR + "/alive.txt", "wb") { |f| f.write(now.to_i.to_s) }
  rescue
  end
end

module Graphics
  class << self
    if method_defined?(:update) && !method_defined?(:__dsalive_update)
      alias __dsalive_update update
      def update(*args)
        __dsalive_update(*args)
        DualScreenExport.heartbeat
      end
    end
  end
end

# The app waits for boot.txt to start. Old state and commands are removed, otherwise
# it shows the previous team on the title screen.
begin
  Dir.mkdir(DualScreenExport::DIR) rescue nil
  ["state.json", "cmd.json", "cmd_result.json", "perf.json", "pc.json"].each do |f|
    path = DualScreenExport::DIR + "/" + f
    File.delete(path) if File.exist?(path) rescue nil
  end
  File.open(DualScreenExport::DIR + "/boot.txt", "wb") { |f| f.write(Time.now.to_i.to_s) }
rescue
end

# While the PC box is open, pc.json has the current box and the Pokémon under the
# cursor. Written once the cursor rests. {"open":false} when you leave.
module DualScreenPC
  FILE  = DualScreenExport::DIR + "/pc.json"
  DELAY = 6   # frames the cursor must rest before writing

  @scene = nil
  @dirty_at = nil

  module_function

  def opened(scene)
    @scene = scene
    @sel = 0
    @in_party = false
    @dirty_at = Graphics.frame_count - DELAY   # write right away
  end

  def hover(scene, selection, party)
    @scene = scene
    @sel = selection
    @in_party = !party.nil?
    @dirty_at = Graphics.frame_count
  end

  def closed
    return if !@scene
    @scene = nil
    @dirty_at = nil
    @mons = @mons_key = nil
    @busy = 0
    write({ "open" => false, "t" => Time.now.to_f })
  end

  def open?; !@scene.nil?; end

  # The box screen's own menus and animations also call scene.update. Don't run app
  # commands there, sorting while the Move menu points at a slot would go wrong.
  def busy_enter; @busy = (@busy || 0) + 1; end
  def busy_leave; @busy = [(@busy || 1) - 1, 0].max; end
  def invalidate; @mons_key = nil; end

  def flush
    return if !@scene || !@dirty_at
    return if Graphics.frame_count - @dirty_at < DELAY
    @dirty_at = nil
    write(build)
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end

  def mini(pkmn)
    return nil if !pkmn
    {
      "name"  => (pkmn.egg? ? "Egg" : pkmn.name),
      "level" => pkmn.level,
      "icon"  => (GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil),
      "shiny" => (pkmn.shiny? rescue false),
      "egg"   => (pkmn.egg? rescue false),
      "types" => ([pkmn.type1, pkmn.type2].compact.uniq.map(&:to_s) rescue []),
      "evo_ready" => ((DualScreenExport.evo_info(pkmn).any? { |e| e["ready"] && e["when"] == "levelup" }) rescue false)
    }
  end

  def full(pkmn)
    return nil if !pkmn
    h = DualScreenExport.mon_info(pkmn)
    h.merge!(DualScreenCheats.editor_fields(pkmn)) if defined?(DualScreenCheats) rescue nil
    h["happiness"] ||= (pkmn.happiness rescue nil)
    h
  end

  def build
    storage = @scene.instance_variable_get(:@storage)
    screen  = @scene.instance_variable_get(:@screen)
    held    = (screen.pbHeldPokemon rescue nil)
    box     = storage.currentBox
    sel     = @sel.to_i
    pkmn = held
    pkmn ||= (@in_party ? storage.party[sel] : storage[box, sel]) if sel >= 0
    {
      "open"     => true,
      "t"        => Time.now.to_f,
      "box"      => box,
      "boxes"    => (storage.maxBoxes rescue 0),
      "box_name" => (storage[box].name rescue "Box #{box + 1}"),
      "mons"     => box_minis(storage, box),
      "in_party" => @in_party,
      "sel"      => sel,
      "held"     => !held.nil?,
      "mon"      => full(pkmn)
    }
  end

  # the 30 entries stay the same while the cursor moves, so reuse them
  def box_minis(storage, box)
    slots = (0...storage.maxPokemon(box)).map { |i| storage[box, i] }
    key = [box] + slots.map { |p| p && [p.object_id, p.species, (p.form rescue 0), p.level, (p.shiny? rescue false)] }
    return @mons if @mons && @mons_key == key
    @mons_key = key
    @mons = slots.map { |p| mini(p) }
  end

  def write(obj)
    DualScreenExport.write_file(FILE, DualScreenExport.json(obj))
  end

  # item evolutions and sorting from the app while the box is open
  def poll_commands(scene)
    return if @in_cmd || !defined?(DualScreenCheats) || (@busy || 0) > 0
    @cmd_frame = (@cmd_frame || 0) + 1
    return if @cmd_frame % 20 != 0
    @in_cmd = true
    if DualScreenCheats.process_commands(scene)
      invalidate
      storage = scene.instance_variable_get(:@storage)
      (scene.pbHardRefresh rescue nil)
      (scene.pbUpdateOverlay(@sel.to_i, @in_party ? storage.party : nil) rescue nil) if @sel
    end
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  ensure
    @in_cmd = false
  end
end

if defined?(PokemonStorageScene)
  class PokemonStorageScene
    alias __dspc_pbStartBox pbStartBox unless method_defined?(:__dspc_pbStartBox)
    def pbStartBox(*args)
      DualScreenPC.opened(self) rescue nil
      __dspc_pbStartBox(*args)
    end

    alias __dspc_pbUpdateOverlay pbUpdateOverlay unless method_defined?(:__dspc_pbUpdateOverlay)
    def pbUpdateOverlay(selection, party = nil)
      DualScreenPC.hover(self, selection, party) rescue nil
      __dspc_pbUpdateOverlay(selection, party)
    end

    alias __dspc_update update unless method_defined?(:__dspc_update)
    def update(*args)
      __dspc_update(*args)
      DualScreenPC.poll_commands(self)
    end

    [:pbShowCommands, :pbDisplay, :pbConfirm, :pbChangeBackground, :pbSwitchBoxToRight,
     :pbSwitchBoxToLeft, :pbJumpToBox, :pbSummary, :pbChooseItem, :pbMark].each do |m|
      next if !method_defined?(m) || method_defined?(:"__dspc_#{m}")
      alias_method :"__dspc_#{m}", m
      define_method(m) do |*args, &blk|
        DualScreenPC.busy_enter
        begin
          send(:"__dspc_#{m}", *args, &blk)
        ensure
          DualScreenPC.busy_leave
        end
      end
    end

    alias __dspc_pbCloseBox pbCloseBox unless method_defined?(:__dspc_pbCloseBox)
    def pbCloseBox(*args)
      __dspc_pbCloseBox(*args)
    ensure
      DualScreenPC.closed rescue nil
    end
  end
end

module Graphics
  class << self
    if method_defined?(:update) && !method_defined?(:__dspc_update)
      alias __dspc_update update
      def update(*args)
        __dspc_update(*args)
        DualScreenPC.flush
      end
    end
  end
end
