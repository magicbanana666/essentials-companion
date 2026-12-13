#===============================================================================
# Dual Screen Companion - Pokémon Infinite Fusion port
#
# One file with the export (state.json / static.json / pc.json, heartbeat
# alive.txt / boot.txt) and the cheats / PokeEditor backend (cmd.json ->
# cmd_result.json, editor.json, perf.json) of the Fire Ash companion plugins,
# adapted to Infinite Fusion 6.x (Essentials v19 fork, $Trainer, fused species).
#
# Same JSON schema as the Fire Ash plugins, plus in state.json and static.json:
#   "game_id": "infinitefusion", "features": [...], "game": "Pokémon Infinite Fusion"
# and, for fused Pokémon/species, "fusion": {"head": {...}, "body": {...}}.
#
# Install: Data/Scripts/998_ZZ_DualScreen/DualScreenCompanion.rb (see INSTALL.md)
# Everything is wrapped in rescue blocks: a failure here never stops the game.
# Only writes inside the game's DualScreen/ folder. No network access.
#===============================================================================
module DualScreenExport
  DIR          = "DualScreen"
  STATE_FILE   = DIR + "/state.json"
  STATIC_FILE  = DIR + "/static.json"
  ERROR_FILE   = DIR + "/error.txt"
  CHECK_FRAMES = 15            # how often (in frames) to look for changes

  GAME_ID   = "infinitefusion"
  HOENN     = ((Settings::GAME_ID rescue nil) == :IF_HOENN)
  GAME_NAME = HOENN ? "Pokémon Infinite Fusion: Hoenn" : "Pokémon Infinite Fusion"
  # Feature keys the companion may show for this game (guide/badges/widescreen
  # are Fire Ash only).
  FEATURES  = ["route", "map", "team", "bag", "battle", "pc", "cheats", "editor"]

  # Base encounter types (IF adds Land1-4, TallGrass and Puddle grass variants)
  BASE_ENC_TYPES = [:Land, :Land1, :Land2, :Land3, :Land4, :TallGrass, :Puddle, :Cave, :Water]

  @frame        = 0
  @last_sig     = nil
  @static_done  = false
  @static_key   = nil
  @errors       = 0
  @species_cache = {}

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
    s = s.scrub("?") rescue s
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

  def fatal?(e)
    e.is_a?(SystemExit) || e.class.name == "Reset"
  end

  #-----------------------------------------------------------------------------
  # Infinite Fusion species helpers
  #-----------------------------------------------------------------------------
  def nb_pokemon
    Settings::NB_POKEMON
  rescue
    (NB_POKEMON rescue 999999)
  end

  def fused_data?(data)
    defined?(GameData::FusedSpecies) && data.is_a?(GameData::FusedSpecies)
  end

  def triple_data?(data)
    data.id_number >= Settings::ZAPMOLCUNO_NB
  rescue
    false
  end

  def dna_icon
    @dna_icon ||= ((pbResolveBitmap("Graphics/Icons/iconDNA") rescue nil) || "Graphics/Icons/iconDNA.png")
  end

  # Graphics/Pokemon/Icons[ shiny]/<SPECIES>[_form].png of a base species
  def base_icon(sp, form = nil, shiny = false)
    form = nil if form == 0
    ret = (GameData::Species.icon_filename(sp, form, 0, shiny) rescue nil)
    ret ||= (GameData::Species.icon_filename(sp) rescue nil) if form || shiny
    ret
  end

  # Icon of any species data. A fused species has no icon file of its own (the
  # game draws head + body at runtime), so the head's icon is used.
  def species_icon(data, form = nil, shiny = false)
    return dna_icon if triple_data?(data)
    return base_icon(data.head_pokemon.species, form, shiny) if fused_data?(data)
    base_icon(data.species, form, shiny)
  end

  def species_name(data)
    data.name
  rescue
    if fused_data?(data)
      "#{data.head_pokemon.name}/#{data.body_pokemon.name}" rescue data.id.to_s
    else
      data.id.to_s
    end
  end

  def species_types(data)
    [data.type1, data.type2].compact.uniq.map(&:to_s)
  rescue
    []
  end

  def part_info(d, form = nil, shiny = false)
    {
      "id"    => d.id.to_s,
      "name"  => species_name(d),
      "num"   => (d.id_number rescue 0),
      "types" => species_types(d),
      "icon"  => species_icon(d, form, shiny)
    }
  end

  def fusion_info(data, head_form = nil, body_form = nil, head_shiny = false, body_shiny = false)
    return nil if !fused_data?(data)
    { "head" => part_info(data.head_pokemon, head_form, head_shiny),
      "body" => part_info(data.body_pokemon, body_form, body_shiny) }
  rescue
    nil
  end

  def species_info(sp)
    key = sp.to_s
    return @species_cache[key] if @species_cache[key]
    data = GameData::Species.get(sp)
    h = {
      "id"    => data.id.to_s,
      "base"  => data.species.to_s,
      "form"  => (data.form rescue 0),
      "name"  => species_name(data),
      "fname" => (data.form_name rescue nil),
      "num"   => (data.id_number rescue 0),
      "types" => species_types(data),
      "icon"  => species_icon(data, (data.form rescue nil))
    }
    f = fusion_info(data)
    h["fusion"] = f if f
    @species_cache[key] = h
  end

  # Icon of a Pokémon (eggs, fused, triple fused, normal)
  def pokemon_icon(pkmn, data = nil)
    return (GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil) if pkmn.egg?
    data ||= pkmn.species_data
    return dna_icon if triple_data?(data)
    if fused_data?(data)
      hs = (pkmn.head_shiny rescue nil)
      hs = (pkmn.shiny? rescue false) if hs.nil?
      return species_icon(data.head_pokemon, (pkmn.spriteform_head rescue nil), hs)
    end
    (GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil) || species_icon(data)
  end

  def pokemon_fusion(pkmn, data = nil)
    data ||= pkmn.species_data
    return nil if !fused_data?(data)
    fusion_info(data, (pkmn.spriteform_head rescue nil), (pkmn.spriteform_body rescue nil),
                !!(pkmn.head_shiny rescue false), !!(pkmn.body_shiny rescue false))
  end

  #-----------------------------------------------------------------------------
  # Encounters (IF switches between normal / remix ("modern") / randomized
  # tables with game switches, like PokemonEncounters#getEncounterMode)
  #-----------------------------------------------------------------------------
  def encounter_mode
    enc = $PokemonEncounters || (PokemonEncounters.new rescue nil)
    (enc.getEncounterMode rescue nil) || GameData::Encounter
  end

  # map id => encounter data of the active mode for the given version, falling
  # back to the normal tables like PokemonEncounters#setup does
  def encounter_data_by_map(version)
    result = {}
    [GameData::Encounter, encounter_mode].uniq.each do |mode|
      best = {}
      mode.each do |enc|
        next if enc.version != version && enc.version != 0
        cur = best[enc.map]
        best[enc.map] = enc if !cur || (cur.version != version && enc.version == version)
      end
      result.merge!(best)
    end
    result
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

  #-----------------------------------------------------------------------------
  # Town map. IF has one region (index 0); the shown image depends on
  # Settings::GAME_ID / postgame (see BetterRegionMap). Most maps have a
  # MapMetadata town_map_position; otherwise the game itself looks for a town
  # map point whose map id (point[4]) is the map, else the last visited town.
  #-----------------------------------------------------------------------------
  def town_points
    (pbLoadTownMapData[0][2] rescue nil) || []
  end

  def town_point_for(map_id)
    return nil if !map_id
    town_points.each { |p| return [p[0], p[1]] if p[4] == map_id }
    nil
  end

  def town_map_pos(map_id)
    md = (GameData::MapMetadata.try_get(map_id) rescue nil)
    pos = md ? md.town_map_position : nil
    if !pos
      pt = town_point_for(map_id) || town_point_for(($Trainer.last_visited_town_map_location rescue nil))
      return pt ? { "region" => 0, "x" => pt[0], "y" => pt[1] } : nil
    end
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

  def region_image(r)
    names = []
    if (Settings::GAME_ID rescue :IF_KANTO) == :IF_KANTO
      names.push("Graphics/Pictures/map/map_postgame") if (isPostgame? rescue false)
      names.push("Graphics/Pictures/map/map")
    else
      names.push("Graphics/Pictures/map/map_hoenn_night") if (PBDayNight.isNight? rescue false)
      names.push("Graphics/Pictures/map/map_hoenn")
    end
    names.push("Graphics/Pictures/" + r[1].to_s) if r && r[1]
    names.each do |n|
      f = (pbResolveBitmap(n) rescue nil)
      return f if f
    end
    "Graphics/Pictures/" + r[1].to_s
  end

  # Pixel size of a PNG (header only), nil if unknown
  def png_size(path)
    head = File.open(path, "rb") { |f| f.read(24) }
    return nil if !head || head.length < 24 || head[1, 3] != "PNG"
    head[16, 8].unpack("NN")
  rescue
    nil
  end

  #-----------------------------------------------------------------------------
  # Static data: region map, map positions, all encounters (per save / mode)
  #-----------------------------------------------------------------------------
  def static_key
    [($Trainer.object_id rescue 0), encounter_mode.name, ($PokemonGlobal.encounter_version rescue 0),
     (isPostgame? rescue false)]
  end

  def export_static
    regions = []
    (pbLoadTownMapData || []).each_with_index do |r, i|
      next regions.push(nil) if !r
      rname = (pbGetMessage(MessageTypes::RegionNames, i) rescue nil)
      rname = r[0] if nil_or_empty?(rname)
      rname = (HOENN ? "Hoenn" : "Kanto") if nil_or_empty?(rname)
      points = (r[2] || []).map do |p|
        pname = (pbGetMessageFromHash(MessageTypes::PlaceNames, p[2]) rescue nil) || p[2]
        poi   = (p[3] && !p[3].to_s.empty?) ? ((pbGetMessageFromHash(MessageTypes::PlaceDescriptions, p[3]) rescue nil) || p[3]) : nil
        { "x" => p[0], "y" => p[1], "name" => pname, "poi" => poi, "switch" => p[7], "map" => p[4] }
      end
      image = region_image(r)
      wh = png_size(image)
      regions.push({ "name" => rname, "image" => image, "points" => points,
                     "w" => (wh ? wh[0] : nil), "h" => (wh ? wh[1] : nil) })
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
    # maps without metadata position but with a town map point
    town_points.each do |p|
      next if !p[4] || maps[p[4].to_s]
      maps[p[4].to_s] = { "name" => (pbGetMapNameFromId(p[4]) rescue p[2].to_s), "pos" => [0, p[0], p[1]], "size" => nil }
    end
    version = ($PokemonGlobal.encounter_version rescue 0) || 0
    encounters = {}
    species = {}
    by_map = encounter_data_by_map(version)
    by_map.keys.sort.each do |map_id|
      enc = by_map[map_id]
      tbl = encounter_table(enc.types)
      next if tbl.empty?
      encounters[map_id.to_s] = {
        "name"  => (pbGetMapNameFromId(map_id) rescue map_id.to_s),
        "types" => tbl
      }
      maps[map_id.to_s] ||= { "name" => encounters[map_id.to_s]["name"], "pos" => nil, "size" => nil }
      tbl.each_value { |rows| rows.each { |r| species[r["sp"]] ||= (species_info(r["sp"]) rescue { "id" => r["sp"], "name" => r["sp"] }) } }
    end
    player_icon = (pbResolveBitmap("Graphics/Pictures/map/location_icon") rescue nil)
    write_file(STATIC_FILE, json({
      "version"     => 1,
      "game"        => GAME_NAME,
      "game_id"     => GAME_ID,
      "features"    => FEATURES,
      "square"      => 16,
      "regions"     => regions,
      "maps"        => maps,
      "encounters"  => encounters,
      "species"     => species,
      "player_icon" => player_icon,
      "encounter_mode" => encounter_mode.name.to_s.sub("GameData::", ""),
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
    BASE_ENC_TYPES.map { |b| enc.find_valid_encounter_type_for_time(b, time) rescue nil }.compact.uniq.map(&:to_s)
  end

  CATEGORIES = ["Physical", "Special", "Status"]

  def move_info(m, pp = nil, total = nil)
    data = (GameData::Move.get(m.id) rescue nil)
    {
      "name"  => (m.name rescue m.id.to_s),
      "type"  => (m.type.to_s rescue ""),
      "cat"   => (CATEGORIES[(data ? data.category : m.category)] rescue ""),
      "power" => (data ? data.base_damage : 0),
      "acc"   => (data ? data.accuracy : 0),
      "pp"    => (pp || m.pp rescue 0),
      "maxpp" => (total || m.total_pp rescue 0),
      "desc"  => (data ? (data.description rescue "") : "")
    }
  end

  def item_name(id)
    return nil if !id
    GameData::Item.get(id).name rescue id.to_s
  end

  def bag_info
    bag = $PokemonBag
    return [] if !bag
    names = (PokemonBag.pocketNames rescue [])
    out = []
    (bag.pockets || []).each_with_index do |pocket, i|
      next if i == 0 || !pocket
      items = pocket.map do |slot|
        id, qty = slot
        { "name" => item_name(id), "qty" => qty, "icon" => (GameData::Item.icon_filename(id) rescue nil) }
      end
      out.push({ "name" => names[i] || "Pocket #{i}", "items" => items })
    end
    out
  end

  def type_chart(types)
    weak = {}; resist = {}; immune = []
    GameData::Type.each do |t|
      next if (t.pseudo_type rescue false)
      v = (Effectiveness.calculate(t.id, *types[0, 3]) rescue nil)
      next if v.nil?
      mult = v / Effectiveness::NORMAL_EFFECTIVE.to_f
      if mult == 0 then immune.push(t.id.to_s)
      elsif mult > 1 then weak[t.id.to_s] = mult
      elsif mult < 1 then resist[t.id.to_s] = mult
      end
    end
    { "weak" => weak, "resist" => resist, "immune" => immune }
  end

  def battler_types(b)
    (b.pbTypes(true) rescue [b.type1, b.type2]).compact.uniq
  end

  def battle_info(battle)
    return nil if !battle
    battlers = battle.instance_variable_get(:@battlers) || []
    foes = []; mine = []
    battlers.each do |b|
      next if !b || (b.fainted? rescue true)
      types = battler_types(b)
      sp = (b.displaySpecies rescue b.species)
      data = (GameData::Species.get(sp) rescue nil)
      shiny = (b.shiny? rescue false)
      icon = nil
      if data && (fused_data?(data) || triple_data?(data))
        icon = species_icon(data, nil, shiny)
      else
        icon = (GameData::Species.icon_filename(sp, (b.displayForm rescue nil), 0, shiny) rescue nil)
        icon ||= (base_icon(sp) rescue nil)
      end
      entry = {
        "index"  => b.index,
        "name"   => (b.name rescue sp.to_s),
        "level"  => b.level,
        "hp"     => b.hp,
        "totalhp"=> (b.totalhp rescue 1),
        "status" => (b.status ? b.status.to_s : "NONE"),
        "types"  => types.map(&:to_s),
        "icon"   => icon,
        "owned"  => (($Trainer.pokedex.owned?(sp)) rescue false)
      }
      f = data ? fusion_info(data) : nil
      entry["fusion"] = f if f
      if b.opposes?
        entry["chart"] = type_chart(types)
        foes.push(entry)
      else
        entry["moves"] = (b.moves || []).map do |m|
          mi = move_info(m, m.pp, (m.total_pp rescue nil))
          mi["vs"] = {}
          battlers.each do |f2|
            next if !f2 || !f2.opposes? || (f2.fainted? rescue true)
            ftypes = battler_types(f2)
            mt = (m.pbCalcType(b) rescue m.type)
            v = (Effectiveness.calculate(mt, *ftypes[0, 3]) rescue nil)
            mi["vs"][f2.index.to_s] = v ? (v / Effectiveness::NORMAL_EFFECTIVE.to_f) : 1
          end
          mi
        end
        mine.push(entry)
      end
    end
    { "wild" => (battle.wildBattle? rescue false), "foes" => foes, "mine" => mine }
  end

  def party_info
    ($Trainer.party || []).map do |pkmn|
      h = mon_info(pkmn)
      h.merge!(DualScreenCheats.editor_fields(pkmn)) rescue nil
      h
    end
  end

  def exp_percent(pkmn)
    gr = pkmn.growth_rate
    gr = GameData::GrowthRate.get(gr) if !gr.is_a?(GameData::GrowthRate)
    lo = gr.minimum_exp_for_level(pkmn.level)
    hi = gr.minimum_exp_for_level([pkmn.level + 1, GameData::GrowthRate.max_level].min)
    hi > lo ? ((pkmn.exp - lo) * 100.0 / (hi - lo)).round : 100
  rescue
    nil
  end

  # Everything the companion shows about one Pokémon (party, PC box)
  def mon_info(pkmn)
    data = (pkmn.species_data rescue nil)
    h = {
      "moves"   => (pkmn.moves || []).map { |m| move_info(m) },
      "ability" => ((a = pkmn.ability) ? a.name : nil rescue nil),
      "nature"  => ((n = pkmn.nature) ? n.name : nil rescue nil),
      "stats"   => ([pkmn.totalhp, pkmn.attack, pkmn.defense, pkmn.spatk, pkmn.spdef, pkmn.speed] rescue []),
      "exp"     => exp_percent(pkmn),
      "name"    => pkmn.name,
      "species" => (data ? species_name(data) : pkmn.species.to_s),
      "level"   => pkmn.level,
      "hp"      => pkmn.hp,
      "totalhp" => pkmn.totalhp,
      "status"  => (pkmn.status ? pkmn.status.to_s : "NONE"),
      "shiny"   => (pkmn.shiny? rescue false) ? true : false,
      "egg"     => (pkmn.egg? rescue false),
      "item"    => ((id = pkmn.item_id) ? (GameData::Item.get(id).name rescue id.to_s) : nil rescue nil),
      "types"   => ([pkmn.type1, pkmn.type2].compact.uniq.map(&:to_s) rescue []),
      "icon"    => (pokemon_icon(pkmn, data) rescue nil),
      "evo"     => (evo_info(pkmn, data) rescue []),
      "pid"     => (pkmn.personalID rescue nil),
      "everstone" => (pkmn.hasItem?(:EVERSTONE) rescue false)
    }
    f = (pokemon_fusion(pkmn, data) rescue nil)
    h["fusion"] = f if f
    h
  end

  # How each Pokémon can evolve and whether it is ready now. Only the side
  # effect free checks (level-up / item use) are run; trade and other
  # evolutions are only described. For a fused Pokémon IF lists both the head
  # and the body evolutions (as fused targets).
  def evo_info(pkmn, data = nil)
    return [] if !pkmn || pkmn.egg? || (pkmn.shadowPokemon? rescue false)
    data ||= pkmn.species_data
    ret = []
    data.get_evolutions(true).each do |to, method, param, prevo|
      next if prevo
      ev = (GameData::Evolution.get(method) rescue nil)
      ptype = ev ? ev.parameter : nil
      to_data = (GameData::Species.get(to) rescue nil)
      h = {
        "to"     => (to_data ? species_name(to_data) : to.to_s),
        "icon"   => (to_data ? species_icon(to_data) : nil),
        "owned"  => ($Trainer.owned?(to) rescue false) ? true : false,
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
      when :Species then h["param"] = ((d = GameData::Species.get(param)) ? species_name(d) : param.to_s rescue param.to_s)
      else
        if method == :Location
          h["param"] = (pbGetMapNameFromId(param) rescue param.to_s)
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
      elsif ev && ev.on_trade_proc
        h["when"] = "trade"
      end
      if method.to_s.start_with?("Happiness") || method == :MaxHappiness || method == :ItemHappiness || method == :HoldItemHappiness
        h["happiness"] = (pkmn.happiness rescue nil)
      end
      ret.push(h)
    end
    ret
  end

  # [dex number, species id] of every base species (fusions are not listed:
  # 582 x 582 of them)
  def base_species
    return @base_species if @base_species
    nb = nb_pokemon
    list = []
    GameData::Species.each do |sp|
      next if (sp.form rescue 0) != 0
      next if sp.id_number < 1 || sp.id_number > nb
      list.push([sp.id_number, sp.id])
    end
    @base_species = list
  end

  # IF keeps seen/owned of base species in arrays indexed by dex number. Read
  # them directly: Pokedex#seen_count/owned_count walk the 582x582 fusion
  # arrays and are too slow to call every few frames.
  def dex_arrays
    dex = $Trainer.pokedex
    [dex.instance_variable_get(:@seen_standard), dex.instance_variable_get(:@owned_standard)]
  rescue
    [nil, nil]
  end

  def dex_lists
    seen = []; owned = []
    ss, os = dex_arrays
    dex = $Trainer.pokedex
    base_species.each do |num, id|
      if ss && os
        seen.push(id.to_s) if ss[num]
        owned.push(id.to_s) if os[num]
      else
        seen.push(id.to_s) if (dex.seen?(id) rescue false)
        owned.push(id.to_s) if (dex.owned?(id) rescue false)
      end
    end
    [seen, owned]
  end

  def signature
    p = $game_player
    party = ($Trainer.party || []).map { |k| [k.species, k.level, k.hp, k.status, k.egg?, (k.item_id rescue nil), k.exp, (k.moves || []).map { |m| [m.id, m.pp] }] }
    bag = ($PokemonBag.pockets.hash rescue 0)
    ss, os = dex_arrays
    [ $game_map.map_id, p.x, p.y, ($PokemonGlobal.surfing rescue false), party,
      ss.hash, os.hash, active_types,
      ($Trainer.badges.hash rescue 0), ($Trainer.money rescue 0), bag ].hash
  end

  def export_state(battle = nil)
    seen, owned = dex_lists
    map_id = $game_map.map_id
    write_file(STATE_FILE, json({
      "t"        => Time.now.to_f,
      "game"     => GAME_NAME,
      "game_id"  => GAME_ID,
      "features" => FEATURES,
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
      "player"   => {
        "name"   => $Trainer.name,
        "badges" => ($Trainer.badge_count rescue 0),
        "badge_list" => (($Trainer.badges || []).map { |b| b ? true : false } rescue []),
        "money"  => ($Trainer.money rescue 0),
        "region" => 0
      }
    }))
  end

  #-----------------------------------------------------------------------------
  # Frames the player has been standing still. Disk writes to shared storage
  # (FUSE on Android) can stall the game, so they only happen when the player
  # has stood still for a moment.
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
    key = static_key
    if !@static_done || key != @static_key
      @static_key = key
      export_static
      @last_sig = nil
    end
    sig = signature
    return if sig == @last_sig
    @last_sig = sig
    export_state
  rescue Exception => e
    raise e if fatal?(e)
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
    raise e if fatal?(e)
    log_error(e)
  end
end

#===============================================================================
# Hooks that survive plugins (same as the Fire Ash plugin): hooks registered
# here are installed immediately and re-installed after PluginManager.runPlugins.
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
        klass = (Object.const_get(klass_name) rescue nil)
        next if !klass
        next if !klass.method_defined?(meth) && !klass.private_method_defined?(meth)
        key = [klass_name, meth]
        next if @installed[key] && klass.instance_method(meth) == @installed[key]
        @n += 1
        orig = :"__dshook_#{meth}_#{@n}"
        klass.send(:alias_method, orig, meth)
        klass.send(:define_method, meth) { |*args, &blk| body.call(self, orig, args, blk) }
        @installed[key] = klass.instance_method(meth)
      rescue Exception => e
        raise e if DualScreenExport.fatal?(e)
        DualScreenExport.log_error(e)
      end
    end
  end
end

if defined?(PluginManager)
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
end

# Battle: export at the start of every round (command phase) and when it ends.
DualScreenHooks.register("PokeBattle_Battle", :pbCommandPhase) do |battle, orig, args, blk|
  DualScreenExport.battle_update(battle)
  battle.send(orig, *args, &blk)
end

DualScreenHooks.register("PokeBattle_Battle", :pbEndOfBattle) do |battle, orig, args, blk|
  ret = battle.send(orig, *args, &blk)
  DualScreenExport.force
  ret
end

#===============================================================================
# Pokémon Storage (PC): while the box screen is open, DualScreen/pc.json holds
# the current box and the Pokémon under the cursor (or held). Written a few
# frames after the cursor stops; {"open":false} on close.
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
    write({ "open" => false, "t" => Time.now.to_f })
  end

  def flush
    return if !@scene || !@dirty_at
    return if Graphics.frame_count - @dirty_at < DELAY
    @dirty_at = nil
    write(build)
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end

  def mini(pkmn)
    return nil if !pkmn
    h = {
      "name"  => (pkmn.egg? ? "Egg" : pkmn.name),
      "level" => pkmn.level,
      "icon"  => (DualScreenExport.pokemon_icon(pkmn) rescue nil),
      "shiny" => (pkmn.shiny? rescue false) ? true : false,
      "egg"   => (pkmn.egg? rescue false),
      "types" => ([pkmn.type1, pkmn.type2].compact.uniq.map(&:to_s) rescue []),
      "evo_ready" => ((DualScreenExport.evo_info(pkmn).any? { |e| e["ready"] && e["when"] == "levelup" }) rescue false)
    }
    f = (DualScreenExport.pokemon_fusion(pkmn) rescue nil)
    h["fusion"] = f if f
    h
  end

  def full(pkmn)
    return nil if !pkmn
    h = DualScreenExport.mon_info(pkmn)
    h.merge!(DualScreenCheats.editor_fields(pkmn)) rescue nil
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
      "mons"     => (0...storage.maxPokemon(box)).map { |i| mini(storage[box, i]) },
      "in_party" => @in_party,
      "sel"      => sel,
      "held"     => !held.nil?,
      "mon"      => full(pkmn)
    }
  end

  def write(obj)
    DualScreenExport.write_file(FILE, DualScreenExport.json(obj))
  end

  # "Use <stone>" / "Sort boxes" from the companion while the box is open: run
  # it right here (see DualScreenCheats.process_commands), then refresh.
  def poll_commands(scene)
    return if @in_cmd
    @cmd_frame = (@cmd_frame || 0) + 1
    return if @cmd_frame % 20 != 0
    @in_cmd = true
    if DualScreenCheats.process_commands(scene)
      storage = scene.instance_variable_get(:@storage)
      (scene.pbHardRefresh rescue nil)
      (scene.pbUpdateOverlay(@sel.to_i, @in_party ? storage.party : nil) rescue nil) if @sel
    end
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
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

    alias __dspc_pbCloseBox pbCloseBox unless method_defined?(:__dspc_pbCloseBox)
    def pbCloseBox(*args)
      __dspc_pbCloseBox(*args)
    ensure
      DualScreenPC.closed rescue nil
    end
  end
end

#===============================================================================
# Cheats / PokeEditor backend. The companion app writes DualScreen/cmd.json;
# it is picked up while you are on the overworld, applied, and the result is
# written to DualScreen/cmd_result.json.
#===============================================================================
module DualScreenCheats
  CMD_FILE    = DualScreenExport::DIR + "/cmd.json"
  RESULT_FILE = DualScreenExport::DIR + "/cmd_result.json"
  EDITOR_FILE = DualScreenExport::DIR + "/editor.json"
  PERF_FILE   = DualScreenExport::DIR + "/perf.json"
  STATS = [:HP, :ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED]

  @frame = 0
  @force_species = nil   # "next wild Pokémon" cheat (session only, not saved)
  @force_shiny = false
  @editor_done = false

  def self.force_species; @force_species; end
  def self.force_shiny; @force_shiny; end
  @fps_frames = 0
  @fps_t = nil

  module_function

  #-----------------------------------------------------------------------------
  # Tiny JSON parser (objects, arrays, strings, numbers, true/false/null)
  #-----------------------------------------------------------------------------
  def parse_json(str)
    @s = str; @i = 0
    j_value
  end

  def j_ws; @i += 1 while @i < @s.length && " \t\r\n".include?(@s[@i]); end

  def j_value
    j_ws
    c = @s[@i]
    case c
    when "{"
      @i += 1; h = {}; j_ws
      if @s[@i] == "}" then @i += 1; return h; end
      loop do
        j_ws; k = j_string; j_ws; @i += 1   # :
        h[k] = j_value; j_ws
        if @s[@i] == "," then @i += 1 else @i += 1; break end
      end
      h
    when "["
      @i += 1; a = []; j_ws
      if @s[@i] == "]" then @i += 1; return a; end
      loop do
        a.push(j_value); j_ws
        if @s[@i] == "," then @i += 1 else @i += 1; break end
      end
      a
    when "\"" then j_string
    when "t" then @i += 4; true
    when "f" then @i += 5; false
    when "n" then @i += 4; nil
    else
      st = @i
      @i += 1 while @i < @s.length && "+-0123456789.eE".include?(@s[@i])
      num = @s[st...@i]
      num.include?(".") || num.include?("e") ? num.to_f : num.to_i
    end
  end

  def j_string
    @i += 1   # opening quote
    out = +""
    while @i < @s.length
      c = @s[@i]
      if c == "\""
        @i += 1; break
      elsif c == "\\"
        n = @s[@i + 1]
        case n
        when "n" then out << "\n"
        when "t" then out << "\t"
        when "r" then out << "\r"
        when "u" then out << [@s[@i + 2, 4].to_i(16)].pack("U"); @i += 4
        else out << n
        end
        @i += 2
      else
        out << c; @i += 1
      end
    end
    out
  end

  #-----------------------------------------------------------------------------
  # Editor data (once per session). Base species only; a fused Pokémon's
  # "sid" (e.g. "B12H34") is not in this list.
  #-----------------------------------------------------------------------------
  def export_editor
    species = []
    nb = DualScreenExport.nb_pokemon
    GameData::Species.each do |sp|
      next if sp.id_number < 1 || sp.id_number > nb
      species.push({
        "id" => sp.id.to_s, "base" => sp.species.to_s, "form" => sp.form, "name" => DualScreenExport.species_name(sp),
        "fname" => (sp.form_name rescue nil), "num" => (sp.id_number rescue 0),
        "types" => DualScreenExport.species_types(sp),
        "icon" => DualScreenExport.base_icon(sp.species, sp.form)
      })
    end
    moves = []
    GameData::Move.each do |m|
      moves.push({ "id" => m.id.to_s, "name" => m.name, "type" => m.type.to_s,
                   "cat" => DualScreenExport::CATEGORIES[m.category] || "", "power" => m.base_damage,
                   "acc" => m.accuracy, "pp" => m.total_pp })
    end
    items = []
    GameData::Item.each do |it|
      items.push({ "id" => it.id.to_s, "name" => it.name, "pocket" => it.pocket,
                   "icon" => (GameData::Item.icon_filename(it.id) rescue nil) })
    end
    natures = []
    GameData::Nature.each do |n|
      ch = (n.stat_changes rescue []) || []
      up = ch.find { |c| c[1] > 0 }; dn = ch.find { |c| c[1] < 0 }
      natures.push({ "id" => n.id.to_s, "name" => n.name, "up" => (up ? up[0].to_s : nil), "down" => (dn ? dn[0].to_s : nil) })
    end
    DualScreenExport.write_file(EDITOR_FILE, DualScreenExport.json({
      "game_id" => DualScreenExport::GAME_ID,
      "species" => species, "moves" => moves, "items" => items, "natures" => natures,
      "pockets" => (PokemonBag.pocketNames rescue []), "generated" => Time.now.to_i
    }))
    @editor_done = true
  end

  # Extra per-Pokémon fields for the editor (merged into party / PC data)
  def editor_fields(pkmn)
    abil = (pkmn.getAbilityList rescue []).map do |a|
      { "id" => a[0].to_s, "name" => (GameData::Ability.get(a[0]).name rescue a[0].to_s), "index" => a[1] }
    end
    learn = []
    begin
      sp = pkmn.species_data
      (sp.moves || []).each { |m| learn.push(m[1].to_s) }
      (sp.tutor_moves || []).each { |m| learn.push(m.to_s) }
      (sp.egg_moves || []).each { |m| learn.push(m.to_s) }
    rescue
    end
    {
      "sid"       => pkmn.species.to_s,
      "form"      => (pkmn.form rescue 0),
      "nature_id" => (pkmn.nature_id.to_s rescue nil),
      "ability_index" => (pkmn.ability_index rescue 0),
      "abilities" => abil,
      "item_id"   => ((id = pkmn.item_id) ? id.to_s : nil rescue nil),
      "move_ids"  => (pkmn.moves || []).map { |m| m.id.to_s },
      "iv"        => STATS.map { |s| (pkmn.iv[s] rescue 0) },
      "ev"        => STATS.map { |s| (pkmn.ev[s] rescue 0) },
      "gender"    => (pkmn.gender rescue 2),
      "happiness" => (pkmn.happiness rescue 0),
      "learnset"  => learn.uniq
    }
  end

  #-----------------------------------------------------------------------------
  # Commands
  #-----------------------------------------------------------------------------
  def sym(v)
    return nil if v.nil? || v.to_s.empty?
    v.to_s.to_sym
  end

  # GameData::Species.get/exists? in IF return PIKACHU for unknown ids, so
  # check the data table (base species) or the fusion id format "B<body>H<head>".
  def valid_species?(s)
    return false if s.nil?
    return true if GameData::Species::DATA.has_key?(s)
    if s.to_s =~ /\AB(\d+)H(\d+)\z/
      nb = DualScreenExport.nb_pokemon
      return [$1.to_i, $2.to_i].all? { |n| n >= 1 && n <= nb }
    end
    false
  end

  def max_level
    GameData::GrowthRate.max_level
  rescue
    100
  end

  def clamp_level(v)
    [[v.to_i, 1].max, max_level].min
  end

  # IF's fast-forward (052_InfiniteFusion/System/Spped Up.rb): $GameSpeed is an
  # index into SPEEDUP_STAGES and is only used in "Toggle" speed-up mode.
  def speed_stages
    defined?(SPEEDUP_STAGES) ? SPEEDUP_STAGES : [1]
  end

  def current_speed
    return 1 if !($PokemonSystem && $PokemonSystem.speedup == 1)
    speed_stages[$GameSpeed.to_i] || 1
  rescue
    1
  end

  def set_speed(value)
    stages = speed_stages
    want = [[value.to_i, 1].max, stages.max].min
    idx = stages.index(want) || stages.each_with_index.min_by { |s, _| (s - want).abs }[1]
    $PokemonSystem.speedup = 1 if want > 1 && $PokemonSystem   # "Speed-up type: Toggle"
    $GameSpeed = idx
    $frame = 0
    got = stages[idx]
    msg = "Game speed #{got}x"
    msg += " (max in Infinite Fusion)" if value.to_i > got && got == stages.max
    msg
  end

  def run(cmd)
    op = cmd["op"]
    case op
    when "money"
      $Trainer.money = cmd["value"].to_i
      "Money set to #{$Trainer.money}"
    when "item"
      id = sym(cmd["id"]); qty = cmd["qty"].to_i
      raise "Unknown item" if !id || !GameData::Item.exists?(id)
      if qty >= 0
        $PokemonBag.pbStoreItem(id, qty) ? "Added #{qty}x #{GameData::Item.get(id).name}" : "Bag is full"
      else
        $PokemonBag.pbDeleteItem(id, -qty)
        "Removed #{-qty}x #{GameData::Item.get(id).name}"
      end
    when "heal"
      $Trainer.party.each { |p| p.heal }
      "Party fully healed"
    when "rare_candy_all"
      lvl = clamp_level(cmd["level"])
      $Trainer.party.each { |p| next if p.egg?; p.level = [lvl, p.level].max; p.calc_stats }
      "Party raised to at least level #{lvl}"
    when "repel"
      $PokemonGlobal.repel = [cmd["steps"].to_i, 0].max
      $PokemonGlobal.repel > 0 ? "Repel active: #{$PokemonGlobal.repel} steps" : "Repel off"
    when "speed"
      set_speed(cmd["value"])
    when "noclip"
      $game_player.through = !!cmd["on"]
      $game_player.through ? "Walk through walls ON" : "Walk through walls OFF"
    when "next_encounter"
      sp = sym(cmd["species"])
      if sp
        raise "Unknown species" if !valid_species?(sp)
        @force_species = GameData::Species.get(sp).id
      else
        @force_species = nil
      end
      @force_shiny = !!cmd["shiny"]
      (@force_species ? "Wild Pokémon: #{DualScreenExport.species_name(GameData::Species.get(@force_species))}" : "Wild Pokémon: normal") + (@force_shiny ? " (shiny)" : "")
    when "pkmn_add"
      sp = sym(cmd["species"]); raise "Unknown species" if !valid_species?(sp)
      pk = Pokemon.new(sp, clamp_level(cmd["level"]))
      pk.shiny = true if cmd["shiny"]
      pk.calc_stats
      full = $Trainer.party_full?
      pbAddPokemonSilent(pk) ? "#{pk.name} added" + (full ? " (sent to the PC)" : "") : "No space left"
    when "pkmn_edit"
      pk = $Trainer.party[cmd["slot"].to_i]
      raise "No Pokémon in that slot" if !pk
      f = cmd["fields"] || {}
      if f["species"] && f["species"] != pk.species.to_s
        s = sym(f["species"]); raise "Unknown species" if !valid_species?(s)
        pk.species = GameData::Species.get(s).species
      end
      (pk.form = f["form"].to_i) if f.has_key?("form") && f["form"] && f["form"].to_i != (pk.form rescue 0)
      pk.level = clamp_level(f["level"]) if f["level"]
      pk.nature = sym(f["nature"]) if f["nature"]
      if f.has_key?("ability_index")
        pk.ability_index = f["ability_index"].to_i
        pk.instance_variable_set(:@ability, nil)
      end
      pk.item = (f["item"].to_s.empty? ? nil : sym(f["item"])) if f.has_key?("item")
      pk.shiny = !!f["shiny"] if f.has_key?("shiny")
      pk.happiness = [[f["happiness"].to_i, 0].max, 255].min if f["happiness"]
      pk.name = f["name"] if f["name"] && !f["name"].empty?
      pk.gender = f["gender"].to_i if f.has_key?("gender") && [0, 1].include?(f["gender"].to_i)
      if f["iv"]
        STATS.each_with_index { |s, i| pk.iv[s] = [[f["iv"][i].to_i, 0].max, 31].min }
      end
      if f["ev"]
        STATS.each_with_index { |s, i| pk.ev[s] = [[f["ev"][i].to_i, 0].max, 252].min }
      end
      if f["moves"]
        ids = f["moves"].map { |m| sym(m) }.compact.select { |m| GameData::Move.exists?(m) }.uniq[0, 4]
        if !ids.empty?
          pk.forget_all_moves
          ids.each { |m| pk.learn_move(m) }
        end
      end
      pk.calc_stats
      pk.heal if f["heal"]
      "#{pk.name} updated"
    when "use_evo_item"
      item = sym(cmd["item"])
      raise "Unknown item" if !item || !GameData::Item.exists?(item)
      iname = GameData::Item.get(item).name
      raise "No #{iname} in your bag" if !$PokemonBag.pbHasItem?(item)
      pk = find_pokemon(cmd["pid"].to_i)
      raise "Pokémon not found" if !pk
      raise "#{pk.name} can't evolve with #{iname} right now" if !pk.check_evolution_on_use_item(item)
      before = pk.species
      pbUseItemOnPokemon(item, pk, ItemScene.new(@pc_scene))
      pk.species != before ? "Evolved into #{pk.speciesName}!" : "#{pk.name} did not evolve"
    when "sort_boxes"
      sort_boxes(cmd["by"].to_s, !!cmd["reverse"])
    else
      raise "Unknown command #{op}"
    end
  end

  def transfer_box?(box)
    defined?(StorageTransferBox) && box.is_a?(StorageTransferBox)
  end

  # Sort every PC box: all boxed Pokémon are collected, sorted and put back
  # from box 1, slot 1 onwards (party untouched, eggs last). IF's Transfer Box
  # (shared between save files) is left alone.
  #   by: "number" (Pokédex number) or "type" (primary type, then number)
  def sort_boxes(by, reverse)
    st = $PokemonStorage
    raise "No PC storage" if !st
    if @pc_scene
      held = (@pc_scene.instance_variable_get(:@screen).pbHeldPokemon rescue nil)
      raise "Put down the Pokémon you are holding first" if held
    end
    slots = []
    (0...st.maxBoxes).each do |b|
      next if transfer_box?(st[b])
      (0...st.maxPokemon(b)).each { |i| slots.push([b, i]) }
    end
    mons = slots.map { |b, i| st[b, i] }.compact
    raise "Your boxes are empty" if mons.empty?
    order = {}
    mons.each_with_index { |p, k| order[p.object_id] = k }
    # fused: sort by head, then body
    num = proc do |p|
      d = (p.species_data rescue nil)
      if d && DualScreenExport.fused_data?(d)
        [d.head_pokemon.id_number, d.body_pokemon.id_number]
      else
        [(d ? d.id_number : 0), 0]
      end
    end
    tnum = proc { |p| (GameData::Type.get(p.type1).id_number rescue 99) }
    eggs, rest = mons.partition { |p| p.egg? }
    rest = rest.sort_by do |p|
      base = num.call(p) + [-p.level]
      (by == "type" ? [tnum.call(p)] + base : base) + [order[p.object_id]]
    end
    rest.reverse! if reverse
    sorted = rest + eggs
    raise "Sort check failed, nothing changed" if sorted.length != mons.length
    slots.each_with_index { |(b, i), k| st[b, i] = sorted[k] }
    after = slots.map { |b, i| st[b, i] }.compact.length
    raise "Sort check failed (#{after}/#{mons.length})" if after != mons.length
    last_box = slots[mons.length - 1][0] + 1
    "Sorted #{mons.length} Pokémon by #{by == "type" ? "type" : "Pokédex number"}#{reverse ? " (reversed)" : ""} into box 1#{last_box > 1 ? "–#{last_box}" : ""}"
  end

  # Party first, then every PC box (personalID is unique per Pokémon)
  def find_pokemon(pid)
    ($Trainer.party || []).each { |p| return p if p && p.personalID == pid }
    st = $PokemonStorage
    if st
      (0...st.maxBoxes).each do |b|
        (0...st.maxPokemon(b)).each { |i| p = st[b, i]; return p if p && p.personalID == pid }
      end
    end
    nil
  end

  # Stand-in for the party screen when the game's item code is run from the
  # companion: messages go to the normal message box, refreshes are no-ops.
  class ItemScene
    def initialize(pc = nil); @pc = pc; end
    def pbDisplay(msg); @pc ? @pc.pbDisplay(msg) : pbMessage(msg); end
    def pbConfirm(msg); pbConfirmMessage(msg); end
    def pbUpdate; @pc.update if @pc; end
    def pbHardRefresh; @pc.pbHardRefresh if @pc; end
    def pbRefresh; @pc.pbRefresh if @pc; end
    def respond_to_missing?(*_args); true; end
    def method_missing(*_args); nil; end
  end

  # Commands that open the game's own scenes (evolution) wait until no event or
  # message is running.
  def busy?
    (pbMapInterpreterRunning? rescue false) ||
      ($game_temp.message_window_showing rescue false) ||
      ($game_player.move_route_forcing rescue false)
  end

  PC_OPS = ["use_evo_item", "sort_boxes"]   # may run while the PC box is open

  # pc_scene: called from the open PC box screen. Only item evolutions and box
  # sorting run there; anything else stays in cmd.json until you are back on
  # the map. Returns true when commands were processed.
  def process_commands(pc_scene = nil)
    return false if !File.exist?(CMD_FILE)
    text = File.open(CMD_FILE, "rb") { |f| f.read }
    data = (parse_json(text.dup.force_encoding("UTF-8")) rescue nil)
    cmds = (data.is_a?(Array) ? data : [data]).compact
    if pc_scene
      return false if cmds.empty? || cmds.any? { |c| !c.is_a?(Hash) || !PC_OPS.include?(c["op"]) }
    elsif text.include?("use_evo_item") && busy?
      return false
    end
    File.delete(CMD_FILE) rescue nil
    @pc_scene = pc_scene
    results = []
    done = {}
    cmds.each do |c|
      next if !c.is_a?(Hash)
      if c["op"] == "use_evo_item"   # a double tap queues the same command twice
        key = [c["pid"], c["item"]]
        next if done[key]
        done[key] = true
      end
      begin
        msg = run(c)
        results.push({ "id" => c["id"], "ok" => true, "msg" => msg.to_s })
      rescue Exception => e
        raise e if DualScreenExport.fatal?(e)
        results.push({ "id" => c["id"], "ok" => false, "msg" => e.message.to_s })
      end
    end
    pbSEPlay("GUI save choice") rescue nil
    DualScreenExport.write_file(RESULT_FILE, DualScreenExport.json({ "t" => Time.now.to_f, "results" => results }))
    DualScreenExport.force
    true
  ensure
    @pc_scene = nil
  end

  #-----------------------------------------------------------------------------
  def update
    @frame += 1
    now = (System.uptime rescue Time.now.to_f)
    @fps_t ||= now
    @fps_fc ||= Graphics.frame_count
    @fps_frames += 1
    if @last_tick
      gap = (now - @last_tick) * 1000.0
      @worst = gap if gap > (@worst || 0) && gap < 5000
      @walk_worst = gap if gap > (@walk_worst || 0) && gap < 5000 && $game_player && $game_player.moving?
    end
    @last_tick = now
    if now - @fps_t >= 2.0 && DualScreenExport.idle?
      dt = now - @fps_t
      drawn = (Graphics.frame_count - @fps_fc) / dt
      DualScreenExport.write_file(PERF_FILE, DualScreenExport.json({
        "fps" => drawn.round(1), "logic" => (@fps_frames / dt).round(1),
        "target" => Graphics.frame_rate, "speed" => current_speed,
        "worst_ms" => (@worst || 0).round(1), "walk_worst_ms" => (@walk_worst || 0).round(1),
        "t" => Time.now.to_f }))
      @fps_t = now; @fps_frames = 0; @fps_fc = Graphics.frame_count; @worst = 0; @walk_worst = 0
    end
    return if @frame % 20 != 0
    return if !DualScreenExport.idle?
    export_editor if !@editor_done && $Trainer
    process_commands if $Trainer
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end
end

# "Next wild Pokémon" cheat: replace the species / make it shiny
DualScreenHooks.register("PokemonEncounters", :choose_wild_pokemon) do |enc, orig, args, blk|
  ret = enc.send(orig, *args, &blk)
  sp = DualScreenCheats.force_species
  ret = [sp, ret[1]] if ret && sp
  ret
end

if defined?(pbGenerateWildPokemon) && !defined?(__dscheats_pbGenerateWildPokemon)
  alias __dscheats_pbGenerateWildPokemon pbGenerateWildPokemon
  def pbGenerateWildPokemon(*args)
    pkmn = __dscheats_pbGenerateWildPokemon(*args)
    begin
      pkmn.shiny = true if pkmn && DualScreenCheats.force_shiny
    rescue
    end
    pkmn
  end
end

#===============================================================================
# Overworld: export + commands on every map frame; also on map change.
#===============================================================================
class Scene_Map
  alias __dualscreen_update update unless method_defined?(:__dualscreen_update)
  def update(*args)
    __dualscreen_update(*args)
    begin
      DualScreenExport.track_idle
      DualScreenExport.update
      DualScreenCheats.update
    rescue Exception => e
      raise e if DualScreenExport.fatal?(e)
      DualScreenExport.log_error(e)
    end
  end
end

begin
  Events.onMapChange += proc { |_sender, _e| DualScreenExport.force rescue nil }
rescue
end

#===============================================================================
# Heartbeat: DualScreen/alive.txt is refreshed every 2 seconds from every
# screen (title, overworld, menus, battles); the companion app uses it to know
# the game is running. Skipped while walking on the map. The PC box export is
# flushed from the same hook.
#===============================================================================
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
    if method_defined?(:update) && !method_defined?(:__dualscreen_gfx_update)
      alias __dualscreen_gfx_update update
      def update(*args)
        __dualscreen_gfx_update(*args)
        DualScreenExport.heartbeat
        DualScreenPC.flush
      end
    end
  end
end

# Signal "the game is starting" right away (the companion auto-start waits for
# this). Remove data from the previous session so the companion doesn't show a
# stale team on the title screen, and drop unprocessed cheat commands.
begin
  Dir.mkdir(DualScreenExport::DIR) rescue nil
  ["state.json", "cmd.json", "cmd_result.json", "perf.json", "pc.json"].each do |f|
    ds_file = DualScreenExport::DIR + "/" + f
    File.delete(ds_file) if File.exist?(ds_file) rescue nil
  end
  File.open(DualScreenExport::DIR + "/boot.txt", "wb") { |f| f.write(Time.now.to_i.to_s) }
rescue
end
#===============================================================================
# JoiPlay controls fix for Pokémon Infinite Fusion (Kanto and Hoenn)
#
# On first start Infinite Fusion copies Data/keybindings.mkxp1 into the game
# folder as its controller layout. In JoiPlay on handhelds such as the AYN Thor
# that layout swaps the d-pad's left and right and moves the confirm button.
# With this block the game skips that copy, so mkxp's default controls are used,
# the same ones Pokémon Fire Ash uses. Delete the already copied
# ".keybindings.mkxp1" in the game folder once after installing this.
#===============================================================================
class PokemonLoadScreen
  def copyKeybindings
  end
end
