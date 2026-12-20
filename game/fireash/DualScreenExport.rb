#===============================================================================
# Dual Screen Export (Fire Ash Companion)
# Writes the current game state to DualScreen/state.json (and the static
# world data to DualScreen/static.json) so a companion app on a second screen
# can show the region map, route encounters and party.
# Everything is wrapped in rescue blocks: a failure here never stops the game.
#===============================================================================
module DualScreenExport
  # FIREASH_DS_DIR: set by the PC companion launcher so the live files land outside
  # the (OneDrive-synced) game folder. Unset (JoiPlay/Thor) -> "DualScreen".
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

  #-----------------------------------------------------------------------------
  # Minimal JSON writer (mkxp has no json extension)
  #-----------------------------------------------------------------------------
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

  #-----------------------------------------------------------------------------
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

  #-----------------------------------------------------------------------------
  # Helpers
  #-----------------------------------------------------------------------------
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

  #-----------------------------------------------------------------------------
  # Static data: region maps, map positions, all encounters (once per session)
  #-----------------------------------------------------------------------------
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

  #-----------------------------------------------------------------------------
  # Dynamic state
  #-----------------------------------------------------------------------------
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

  # Everything the companion shows about one Pokémon (party, PC box)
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

  # How each Pokémon can evolve and whether it is ready now. Only the side
  # effect free checks (level-up / item use) are run; trade, battle and event
  # evolutions are only described.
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

  # Trainer card data for the Home tab. playtime = seconds (same formula as the
  # game's trainer card); repel = steps left on the active Repel (0 = none).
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

  #-----------------------------------------------------------------------------
  # Frames the player has been standing still. Disk writes to shared storage
  # (FUSE on Android) can stall the game, so they only happen when the player
  # has stood still for a moment, never on the single frame between two steps
  # while a direction is held.
  IDLE_FRAMES = 8
  @still = 0

  def track_idle
    p = $game_player
    moving = p && (p.moving? || (p.jumping? rescue false) || ($game_temp.player_transferring rescue false))
    @still = moving ? 0 : @still + 1
    @idle_fc = Graphics.frame_count
  end

  # Also idle when the map is not being updated (battle, menus run their own loop)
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

#===============================================================================
# Hooks that survive plugins.
# Essentials loads PluginScripts.rxdata *after* Scripts.rxdata, and plugins
# (e.g. ZUD, v19.1 Hotfixes) redefine some battle/encounter methods, which
# would silently remove a normal alias-based hook. Hooks registered here are
# installed immediately and re-installed after PluginManager.runPlugins.
#===============================================================================
module DualScreenHooks
  @hooks = []        # [class name, method, body]
  @installed = {}    # [class name, method] => UnboundMethod of our wrapper
  @n = 0

  # body receives (object, original method name, args, block)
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

# Icon paths never change while the game runs, but every lookup costs several
# file checks on Android storage (pbResolveBitmap). With full PC boxes / bags that
# was hundreds of file operations per cursor stop: the game hung and button presses
# were lost. Cache them (after ZUD's redefinition: hooks are re-installed after plugins).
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

# Battle: export at the start of every round (command phase) and when it ends.
DualScreenHooks.register("PokeBattle_Battle", :pbCommandPhase) do |battle, orig, args, blk|
  DualScreenExport.battle_update(battle)
  battle.send(orig, *args, &blk)
end

DualScreenHooks.register("PokeBattle_Battle", :pbEndOfBattle) do |battle, orig, args, blk|
  ret = battle.send(orig, *args, &blk)
  # Write "no battle" right away (still on the battle screen, so no walking stutter);
  # waiting for the idle export kept the finished battle on the companion while the
  # player walked on.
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

# Heartbeat: DualScreen/alive.txt is refreshed every 2 seconds from every
# screen (title, overworld, menus, battles). The companion app's watcher uses it
# (4 s window) to know that Fire Ash (and not another JoiPlay game) is running,
# only to decide when to show the overlay. Skipped while walking on the map:
# the overlay is already up then, and the write would cause a hitch.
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

# Signal "Fire Ash is starting" right away (the companion auto-start waits for this).
# Also remove data from the previous session so the companion doesn't show a
# stale team/badges on the title screen, and drop unprocessed cheat commands.
begin
  Dir.mkdir(DualScreenExport::DIR) rescue nil
  ["state.json", "cmd.json", "cmd_result.json", "perf.json", "pc.json"].each do |f|
    path = DualScreenExport::DIR + "/" + f
    File.delete(path) if File.exist?(path) rescue nil
  end
  File.open(DualScreenExport::DIR + "/boot.txt", "wb") { |f| f.write(Time.now.to_i.to_s) }
rescue
end

#===============================================================================
# Pokémon Storage (PC): while the box screen is open, DualScreen/pc.json holds
# the current box and the Pokémon under the cursor (or held), so the companion
# can show a PC view with stats and evolution info. Written a few frames after
# the cursor stops (not on every step while scrolling); {"open":false} on close.
#===============================================================================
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

  # The game's own dialogs and animations inside the box screen (command menu,
  # messages, box slides) also call scene.update: companion commands must not run
  # there (e.g. a sort while the Move/Release menu points at a slot).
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

  # The 30 box entries only change when the box or its contents change: reuse them
  # on plain cursor moves (only the Pokémon under the cursor is built each time).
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

  # "Use <stone>" from the companion while the box is open: run it right here
  # (see DualScreenCheats.process_commands), then refresh the box screen.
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

#===============================================================================
# Battle insight for the companion's Battle tab (feature "battleinfo"):
# foe ability/item/stat stages/nature/IVs/EV yield, field state, the trainer's
# team, catch chance per ball, damage ranges per move (both ways) and priority/
# speed. Runs once per command phase (battle_info is only called from the
# pbCommandPhase hook). Strictly read-only: damage comes from the game's own
# pbCalcDamage inside a sandbox (forced min/max roll, no crits, messages sent to
# a null scene, battler/field/side state restored afterwards). Anything that
# raises is left out of the export.
#===============================================================================
module DualScreenBattle
  STAT_KEYS  = [:HP, :ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED]
  STAGE_KEYS = [:ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED, :ACCURACY, :EVASION]
  # pbCalcDamage owners whose code is known to be side-effect free
  SAFE_CALC  = ["PokeBattle_Move", "PokeBattle_FixedDamageMove"]
  ULTRA_BEASTS = [:NIHILEGO, :BUZZWOLE, :PHEROMOSA, :XURKITREE, :CELESTEELA,
                  :KARTANA, :GUZZLORD, :POIPOLE, :NAGANADEL, :STAKATAKA, :BLACEPHALON]
  # move type => abilities that make the target immune (handled by
  # pbSuccessCheckAgainstTarget in the game, which has side effects)
  IMMUNE_ABILITIES = {
    :ELECTRIC => [:VOLTABSORB, :LIGHTNINGROD, :MOTORDRIVE],
    :WATER    => [:WATERABSORB, :STORMDRAIN, :DRYSKIN],
    :FIRE     => [:FLASHFIRE],
    :GRASS    => [:SAPSIPPER]
  }
  SIDE_EFFECTS = [:Reflect, :LightScreen, :AuroraVeil, :Tailwind, :Spikes, :ToxicSpikes, :StealthRock, :StickyWeb]

  # Swallows messages/animations of code run in the sandbox
  class NullScene
    def method_missing(*_args); nil; end
    def respond_to_missing?(*_args); true; end
  end

  @roll = nil   # nil normally; :min / :max while computing damage
  @logged = 0

  def self.roll; @roll; end

  # Damage is only computed when our pbRandom/pbIsCritical? hooks are in place
  # (otherwise the calculation would consume the battle's random numbers).
  def self.hooked?(battle = nil)
    inst = DualScreenHooks.instance_variable_get(:@installed) || {}
    ok = [["PokeBattle_Battle", :pbRandom], ["PokeBattle_Move", :pbIsCritical?]].all? do |k, m|
      inst[[k, m]] && Object.const_get(k).instance_method(m) == inst[[k, m]]
    end
    # recorded/Safari battles have their own pbRandom
    ok &&= battle.method(:pbRandom).owner == PokeBattle_Battle if battle
    ok
  rescue
    false
  end

  def self.safe(log = true)
    yield
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    if log && @logged < 5
      @logged += 1
      DualScreenExport.log_error(e) rescue nil
    end
    nil
  end

  #-----------------------------------------------------------------------------
  def self.enrich(battle, ret)
    battlers = ((battle.battlers rescue nil) || battle.instance_variable_get(:@battlers) || []).compact
    by_idx = {}
    battlers.each { |b| by_idx[b.index] = b }
    live = battlers.select { |b| !(b.fainted? rescue true) }
    foes = live.select { |b| (b.opposes? rescue false) }
    mine = live.reject { |b| (b.opposes? rescue true) }
    calc = hooked?(battle)
    ret["v"] = 2
    ret["field"] = safe { field_info(battle) }
    (ret["foes"] || []).each do |f|
      b = by_idx[f["index"]]
      next if !b
      info = safe { mon_extra(b, true) }
      f.merge!(info) if info
      f["catch"] = safe { catch_chances(battle, b) } if ret["wild"]
      f["moves"] = safe { (b.moves || []).map { |m| move_entry(battle, b, m, calc ? mine : []) } }
    end
    (ret["mine"] || []).each do |m|
      b = by_idx[m["index"]]
      next if !b
      info = safe { mon_extra(b, false) }
      m.merge!(info) if info
      (b.moves || []).each_with_index do |mv, i|
        e = (m["moves"] || [])[i]
        next if !e
        e["pri"] = safe { priority(battle, b, mv) }
        e["dmg"] = safe { damage_map(battle, b, mv, foes) } if calc
      end
    end
    ret["trainer"] = safe { trainer_info(battle) } if !ret["wild"]
    ret
  end

  #-----------------------------------------------------------------------------
  # Foe / own battler details
  #-----------------------------------------------------------------------------
  def self.mon_extra(b, foe)
    pkmn = (b.pokemon rescue nil)
    h = {}
    h["speed"]  = (b.pbSpeed rescue nil)
    h["atk"]    = (b.attack rescue nil)
    h["spa"]    = (b.spatk rescue nil)
    st = {}
    STAGE_KEYS.each { |s| v = (b.stages[s] rescue 0).to_i; st[s.to_s] = v if v != 0 }
    h["stages"] = st
    ab = (b.ability rescue nil)
    h["ability"] = ab ? { "name" => (ab.name rescue ab.to_s), "desc" => (ab.description rescue "") } : nil
    pa = (b.passive rescue nil)
    h["passive"] = { "name" => (pa.name rescue pa.to_s), "desc" => (pa.description rescue "") } if pa
    it = (b.item rescue nil)
    h["item"] = it ? { "name" => (it.name rescue it.to_s), "desc" => (it.description rescue ""),
                       "icon" => (GameData::Item.icon_filename(it.id) rescue nil) } : nil
    h["party_idx"] = (b.pokemonIndex rescue nil) if !foe
    if foe && pkmn
      h["nature"]   = (pkmn.nature.name rescue nil)
      h["ivs"]      = (STAT_KEYS.map { |s| pkmn.iv[s].to_i } rescue nil)
      evs = (pkmn.species_data.evs rescue nil) || {}
      h["ev_yield"] = STAT_KEYS.map { |s| (evs[s] rescue 0).to_i }
    end
    h
  end

  def self.field_info(battle)
    f = battle.field
    w = (battle.pbWeather rescue f.weather)
    t = (f.terrain rescue nil)
    h = {
      "weather"       => (w && w != :None) ? (GameData::BattleWeather.get(w).name rescue w.to_s) : nil,
      "weather_turns" => (f.weatherDuration rescue nil),
      "terrain"       => (t && t != :None) ? (GameData::BattleTerrain.get(t).name rescue t.to_s) : nil,
      "terrain_turns" => (f.terrainDuration rescue nil),
      "trick_room"    => (f.effects[PBEffects::TrickRoom].to_i rescue 0)
    }
    z = (f.zone rescue nil)
    h["zone"] = z.to_s if z && z != :None
    h["sides"] = (0..1).map do |i|
      s = {}
      SIDE_EFFECTS.each do |e|
        v = (battle.sides[i].effects[PBEffects.const_get(e)] rescue nil)
        v = (v ? 1 : 0) if v == true || v == false
        s[e.to_s] = v.to_i if v && v.to_i > 0
      end
      s
    end
    h
  end

  def self.trainer_info(battle)
    opp = (battle.opponent rescue nil)
    return nil if !opp
    names = (opp.is_a?(Array) ? opp : [opp]).map { |t| (t.full_name rescue t.name rescue "Trainer") }
    active = (battle.battlers || []).compact.select { |b| (b.opposes? rescue false) }.map { |b| (b.pokemon rescue nil) }.compact
    party = (battle.pbParty(1) rescue []) || []
    team = party.map do |pk|
      next nil if !pk || (pk.egg? rescue false)
      { "name"    => (pk.name rescue "?"),
        "level"   => (pk.level rescue 0),
        "icon"    => (GameData::Species.icon_filename_from_pokemon(pk) rescue nil),
        "fainted" => (pk.fainted? rescue false),
        "active"  => active.any? { |a| a.equal?(pk) } }
    end.compact
    { "names" => names, "team" => team }
  end

  #-----------------------------------------------------------------------------
  # Catch chance (port of PokeBattle_Battle#pbCaptureCalc, v19.1): the chance
  # that the ball catches the foe right now, critical captures included.
  #-----------------------------------------------------------------------------
  def self.catch_chances(battle, b)
    bag = $PokemonBag
    return [] if !bag || !b
    seen = {}
    out = []
    (bag.pockets || []).each do |pocket|
      (pocket || []).each do |slot|
        id, qty = slot
        itm = (GameData::Item.try_get(id) rescue nil)
        next if !itm || seen[itm.id] || !(itm.is_poke_ball? rescue false)
        seen[itm.id] = true
        pct = safe(false) { catch_pct(battle, b, itm.id) }
        next if pct.nil?
        out.push({ "ball" => itm.name, "id" => itm.id.to_s, "qty" => qty,
                   "icon" => (GameData::Item.icon_filename(itm.id) rescue nil), "pct" => pct })
      end
    end
    out.sort_by { |h| [-h["pct"], h["ball"].to_s] }
  end

  def self.catch_pct(battle, b, ball)
    pkmn = b.pokemon
    rate = pkmn.species_data.catch_rate
    ub = ULTRA_BEASTS.include?(pkmn.species)
    if !ub || ball == :BEASTBALL
      rate = BallHandlers.modifyCatchRate(ball, rate, battle, b, ub)
    else
      rate /= 10
    end
    a = b.totalhp
    hp = b.hp
    x = ((3 * a - 2 * hp) * rate.to_f) / (3 * a)
    if b.status == :SLEEP || b.status == :FROZEN
      x *= 2.5
    elsif b.status != :NONE
      x *= 1.5
    end
    x = x.floor
    x = 1 if x < 1
    return 100.0 if x >= 255 || BallHandlers.isUnconditional?(ball, battle, b)
    y = (65536 / ((255.0 / x)**0.1875)).floor
    p = [y / 65536.0, 1.0].min
    c = 0
    if (Settings::ENABLE_CRITICAL_CAPTURES rescue false)
      owned = ($Trainer.pokedex.owned_count rescue 0)
      if owned > 600 then c = x * 5 / 12
      elsif owned > 450 then c = x * 4 / 12
      elsif owned > 300 then c = x * 3 / 12
      elsif owned > 150 then c = x * 2 / 12
      elsif owned > 30 then c = x / 12
      end
    end
    rolls = ((GameData::Item.exists?(:CATCHINGCHARM) && $PokemonBag.pbHasItem?(:CATCHINGCHARM)) rescue false) ? 3 : 1
    q = c > 0 ? [c / 256.0, 1.0].min : 0.0
    total = 0.0
    miss = 1.0
    rolls.times { total += miss * q * p; miss *= (1 - q) }
    total += miss * (p**4)
    (total * 1000).round / 10.0
  end

  #-----------------------------------------------------------------------------
  # Damage / priority through the real pipeline, in a sandbox
  #-----------------------------------------------------------------------------
  def self.snapshot(obj)
    obj.instance_variables.map { |v| [v, obj.instance_variable_get(v)] }
  end

  def self.restore(obj, snap)
    snap.each { |v, val| obj.instance_variable_set(v, val) }
    added = obj.instance_variables - snap.map { |v, _| v }
    added.each { |v| obj.send(:remove_instance_variable, v) rescue nil }
  end

  def self.sandbox(battle, move)
    battlers = ((battle.battlers rescue nil) || []).compact
    saved = [[battle, snapshot(battle)], [move, snapshot(move)]]
    inner = []   # [container, copy] mutated in place by game code
    battlers.each do |b|
      saved.push([b, snapshot(b)])
      ds = (b.damageState rescue nil)
      saved.push([ds, snapshot(ds)]) if ds
      pk = (b.pokemon rescue nil)
      saved.push([pk, snapshot(pk)]) if pk
      inner.push([b.effects, b.effects.dup]) if (b.effects rescue nil)
      inner.push([b.stages, b.stages.dup]) if (b.stages rescue nil)
    end
    f = (battle.field rescue nil)
    if f
      saved.push([f, snapshot(f)])
      inner.push([f.effects, f.effects.dup]) if (f.effects rescue nil)
    end
    ((battle.sides rescue nil) || []).each { |s| inner.push([s.effects, s.effects.dup]) if (s.effects rescue nil) }
    ((battle.positions rescue nil) || []).each { |s| inner.push([s.effects, s.effects.dup]) if s && (s.effects rescue nil) }
    battle.instance_variable_set(:@scene, NullScene.new)
    yield
  ensure
    @roll = nil
    (inner || []).each { |obj, copy| obj.replace(copy) rescue nil }
    (saved || []).reverse_each { |obj, snap| restore(obj, snap) rescue nil }
  end

  def self.priority(battle, b, move)
    ret = nil
    sandbox(battle, move) do
      pri = move.priority.to_i
      if (b.abilityActive? rescue false)
        pri = BattleHandlers.triggerPriorityChangeAbility(b.ability, b, move, pri) rescue pri
      end
      ret = pri.to_i
    end
    ret
  end

  def self.immune_by_ability?(user, target, move, type, type_mod)
    return false if (user.hasMoldBreaker? rescue false)
    return true if type == :GROUND && (target.airborne? rescue false) && !(move.hitsFlyingTargets? rescue false)
    return true if (target.hasActiveAbility?(:WONDERGUARD) rescue false) &&
                   type_mod.to_f <= Effectiveness::NORMAL_EFFECTIVE
    list = IMMUNE_ABILITIES[type]
    return true if list && (target.hasActiveAbility?(list) rescue false)
    return true if (move.soundMove? rescue false) && (target.hasActiveAbility?(:SOUNDPROOF) rescue false)
    return true if (move.bombMove? rescue false) && (target.hasActiveAbility?(:BULLETPROOF) rescue false)
    false
  end

  # Number of targets a spread move hits (for the 0.75x spread modifier)
  def self.num_targets(battle, user, move, foes)
    t = move.pbTarget(user)
    return 1 if t.num_targets <= 1
    n = foes.size
    n += (battle.battlers || []).compact.count { |b| !b.fainted? && !b.equal?(user) && !b.opposes?(user.index) } if t.id.to_s.include?("Others") || t.id.to_s.include?("AllBattlers")
    [n, 1].max
  end

  # {"min"=>, "max"=>, "hits"=>[lo,hi]?, "immune"=>true?} or nil if unknown
  def self.damage(battle, user, target, move, ntargets)
    return nil if !move || move.statusMove?
    owner = move.method(:pbCalcDamage).owner.name rescue nil
    return nil if !SAFE_CALC.include?(owner)
    return nil if (move.method(:pbIsCritical?).owner.name rescue nil) != "PokeBattle_Move"
    out = nil
    sandbox(battle, move) do
      type = move.pbCalcType(user)
      move.calcType = type
      tm = move.pbCalcTypeMod(type, user, target)
      if tm.to_f == 0 || immune_by_ability?(user, target, move, type, tm)
        out = { "min" => 0, "max" => 0, "immune" => true }
      else
        vals = [:min, :max].map do |r|
          @roll = r
          ds = target.damageState
          ds.reset
          ds.typeMod = tm
          ds.initialHP = target.hp
          hits = (move.multiHitMove? ? move.pbNumHits(user, [target]).to_i : 1) rescue 1
          hits = 1 if hits < 1
          move.pbCalcDamage(user, target, ntargets)
          [ds.calcDamage.to_i * hits, hits]
        end
        out = { "min" => vals[0][0], "max" => vals[1][0] }
        out["hits"] = [vals[0][1], vals[1][1]] if vals[1][1] > 1
      end
    end
    out
  end

  def self.damage_map(battle, user, move, targets)
    return nil if move.statusMove?
    n = num_targets(battle, user, move, targets) rescue 1
    h = {}
    targets.each do |t|
      d = safe(false) { damage(battle, user, t, move, n) }
      h[t.index.to_s] = d if d
    end
    h
  end

  # A foe's move: basics, priority, damage vs our active Pokémon and type
  # effectiveness vs every party member (for switch-in suggestions)
  def self.move_entry(battle, b, m, mine)
    e = DualScreenExport.move_info(m, m.pp, (m.total_pp rescue nil))
    e.delete("desc")
    e["pri"] = safe(false) { priority(battle, b, m) }
    e["stab"] = !!(b.pbHasType?(m.type) rescue false)
    e["dmg"] = safe(false) { damage_map(battle, b, m, mine) }
    if !(m.statusMove? rescue true)
      e["party_eff"] = ($Trainer.party || []).map do |pk|
        types = ([pk.type1, pk.type2].compact.uniq rescue [])
        v = (Effectiveness.calculate(m.type, *types[0, 3]) rescue nil)
        v ? (v / Effectiveness::NORMAL_EFFECTIVE.to_f) : 1
      end
    end
    e
  end
end

# Forced damage roll / no crits while DualScreenBattle computes damage
DualScreenHooks.register("PokeBattle_Battle", :pbRandom) do |battle, orig, args, blk|
  r = DualScreenBattle.roll
  if r.nil?
    battle.send(orig, *args, &blk)
  else
    r == :max ? [args[0].to_i - 1, 0].max : 0
  end
end

DualScreenHooks.register("PokeBattle_Move", :pbIsCritical?) do |move, orig, args, blk|
  DualScreenBattle.roll.nil? ? move.send(orig, *args, &blk) : false
end
