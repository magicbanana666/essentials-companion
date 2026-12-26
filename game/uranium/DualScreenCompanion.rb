# Companion plugin for Pokemon Uranium 1.4.x (old Essentials, v16/v17). Port of
# DualScreenExport.rb and DualScreenCheats.rb from Fire Ash, with the same JSON files.
#
# Things to watch out for in this file:
#   - it may run on Ruby 1.8, so no "a: 1" hashes, ->, &., keyword args, %i[], &:sym,
#     String#ord, Float#round(n) or block args in blocks, and only str[i, 1]
#   - keep it ASCII. Text from the game is copied to the JSON as raw bytes.
#   - rescue every hook, errors go to DualScreen/error.txt
#   - stay away from the online stuff (GTS, Wonder Trade, PvP), and don't add instance
#     variables to PokeBattle_Pokemon: the online code dumps those with Marshal
module DualScreenExport
  DIR          = "DualScreen"
  STATE_FILE   = DIR + "/state.json"
  STATIC_FILE  = DIR + "/static.json"
  ERROR_FILE   = DIR + "/error.txt"
  CHECK_FRAMES = 15            # how often (in frames) to look for changes
  IDLE_FRAMES  = 8             # frames standing still before disk I/O
  SQUARE       = 16            # town map square size in pixels (PScreen_RegionMap)

  GAME_ID   = "uranium"
  GAME_NAME = "Pok\303\251mon Uranium"   # UTF-8 bytes, kept ASCII in source
  FEATURES  = ["route", "map", "team", "bag", "battle", "pc", "cheats", "editor", "field", "battleinfo",
               "progress", "dex", "nuzlocke", "hunt", "badges"]

  CATEGORIES   = ["Physical", "Special", "Status"]
  STATUS_NAMES = ["NONE", "SLEEP", "POISON", "BURN", "PARALYSIS", "FROZEN"]
  # only export these battles, not the ones the online code downloads
  BATTLE_CLASSES = ["PokeBattle_Battle", "PokeBattle_BugContestBattle",
                    "PokeBattle_BattlePalace", "PokeBattle_BattleArena"]

  @frame       = 0
  @last_sig    = nil
  @static_done = false
  @errors      = 0
  @still       = 0
  @idle_fc     = 0
  @alive_at    = 0.0

  def self.fatal?(e)
    return true if e.is_a?(SystemExit)
    return true if e.class.name == "Reset"
    return true if defined?(Hangup) && e.is_a?(Hangup)
    false
  end

  def self.log_error(e)
    @errors += 1
    return if @errors > 20
    Dir.mkdir(DIR) rescue nil
    File.open(ERROR_FILE, "ab") do |f|
      f.write("[" + Time.now.to_s + "] " + e.class.to_s + ": " + bin(e.message) + "\n" +
              (e.backtrace || [])[0, 6].join("\n") + "\n\n")
    end
  rescue
  end

  # small JSON writer, RGSS has none
  def self.bin(s)
    s = s.to_s.dup
    s.force_encoding("ASCII-8BIT") if s.respond_to?(:force_encoding)
    s
  end

  def self.json(obj)
    case obj
    when nil then "null"
    when true then "true"
    when false then "false"
    when Integer then obj.to_s
    when Float then (obj.finite? ? ((obj * 1000).round / 1000.0).to_s : "0")
    when Symbol then json_str(obj.to_s)
    when String then json_str(obj)
    when Array then "[" + obj.map { |v| json(v) }.join(",") + "]"
    when Hash
      parts = []
      obj.each { |k, v| parts.push(json_str(k.to_s) + ":" + json(v)) }
      "{" + parts.join(",") + "}"
    else json_str(obj.class.to_s)   # never call to_s on game objects
    end
  end

  def self.json_str(s)
    out = bin(s).gsub(/[\\"\x00-\x1f]/) do |c|
      case c
      when "\\" then "\\\\"
      when "\"" then "\\\""
      when "\n" then "\\n"
      when "\r" then "\\r"
      when "\t" then "\\t"
      else sprintf("\\u%04x", c.unpack("C")[0])
      end
    end
    "\"" + out + "\""
  end

  def self.write_file(path, text)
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

  # PBSpecies, PBItems and so on come from Data/Constants.rxdata
  def self.const_map(mod)
    @cmaps ||= {}
    key = mod.to_s
    return @cmaps[key] if @cmaps[key]
    h = {}
    list = (mod.constants(false) rescue mod.constants)
    list.each do |c|
      v = (mod.const_get(c) rescue nil)
      next if !v.is_a?(Integer)
      h[v] = c.to_s if !h[v]
    end
    @cmaps[key] = h
  end

  # "ORCHYNX" -> id, -1 if unknown
  def self.const_id(mod, name)
    return -1 if name.nil? || name.to_s.empty?
    return name if name.is_a?(Integer)
    return -1 if name.to_s !~ /\A[A-Z][A-Z0-9_]*\z/
    v = (mod.const_get(name.to_s) rescue nil)
    v.is_a?(Integer) ? v : -1
  end

  def self.sid(sp);   const_map(PBSpecies)[sp] || sp.to_s; end
  def self.iid(it);   const_map(PBItems)[it] || it.to_s; end
  def self.mid(mv);   const_map(PBMoves)[mv] || mv.to_s; end
  def self.type_name(t); const_map(PBTypes)[t] || "QMARKS"; end

  def self.species_name(sp); (PBSpecies.getName(sp) rescue sid(sp)); end
  def self.item_name(it);    (PBItems.getName(it) rescue iid(it)); end
  def self.move_name(mv);    (PBMoves.getName(mv) rescue mid(mv)); end

  def self.status_name(s)
    STATUS_NAMES[s.to_i] || "NONE"
  end

  # one byte from dexdata.dat, see pbOpenDexData
  def self.dex_byte(sp, offset)
    d = pbOpenDexData
    pbDexDataOffset(d, sp, offset)
    v = d.fgetb
    d.close
    v
  end

  def self.species_type_ids(sp)
    @sptypes ||= {}
    @sptypes[sp] ||= [dex_byte(sp, 8), dex_byte(sp, 9)].uniq
  end

  # icons that really exist: Graphics/Icons/iconNNN[f][s][_form].png and itemNNN.png
  def self.file?(path)
    @fcache ||= {}
    return @fcache[path] if @fcache.has_key?(path)
    @fcache[path] = (File.exist?(path) rescue false)
  end

  def self.species_icon(sp, form = 0, shiny = false, female = false, egg = false)
    if egg
      p = sprintf("Graphics/Icons/icon%03degg.png", sp)
      return p if file?(p)
      return "Graphics/Icons/iconEgg.png"
    end
    forms   = (form && form > 0) ? ["_" + form.to_s, ""] : [""]
    shinies = shiny ? ["s", ""] : [""]
    genders = female ? ["f", ""] : [""]
    forms.each do |f|
      shinies.each do |s|
        genders.each do |g|
          p = sprintf("Graphics/Icons/icon%03d%s%s%s.png", sp, g, s, f)
          return p if file?(p)
        end
      end
    end
    "Graphics/Icons/icon000.png"
  end

  def self.mon_icon(pkmn, form = nil)
    form = (pkmn.form rescue 0) if form.nil?
    species_icon(pkmn.species, form, (pkmn.isShiny? rescue false),
                 ((pkmn.gender == 1) rescue false), (pkmn.egg? rescue false))
  end

  def self.item_icon(it)
    return nil if !it || it <= 0
    p = sprintf("Graphics/Icons/item%03d.png", it)
    file?(p) ? p : nil
  end

  def self.species_info(sp)
    {
      "id"    => sid(sp),
      "base"  => sid(sp),
      "form"  => 0,
      "name"  => species_name(sp),
      "fname" => nil,
      "num"   => sp,
      "types" => species_type_ids(sp).map { |t| type_name(t) },
      "icon"  => species_icon(sp)
    }
  end

  def self.png_size(path)
    d = File.open(path, "rb") { |f| f.read(24) }
    return nil if !d || d.length < 24
    [d[16, 4].unpack("N")[0], d[20, 4].unpack("N")[0]]
  rescue
    nil
  end

  # maps and encounters, once per session
  # encounters.dat is { map_id => [densities, [enctype => [[species, min, max], ...]]] },
  # the chance per slot is in EncounterTypes::EnctypeChances
  def self.encounter_table(enctypes)
    ret = {}
    names = EncounterTypes::Names
    (enctypes || []).each_with_index do |list, type|
      next if !list || list.empty? || !names[type]
      chances = EncounterTypes::EnctypeChances[type] || []
      agg = {}
      order = []
      total = 0
      list.each_with_index do |slot, i|
        next if !slot
        sp = slot[0]; minl = slot[1]; maxl = slot[2] || slot[1]
        next if !sp || sp <= 0
        prob = chances[i] || 0
        total += prob
        key = sid(sp)
        if !agg[key]
          agg[key] = { "sp" => key, "chance" => 0, "min" => minl, "max" => maxl, "_n" => sp }
          order.push(key)
        end
        agg[key]["chance"] += prob
        agg[key]["min"] = minl if minl < agg[key]["min"]
        agg[key]["max"] = maxl if maxl > agg[key]["max"]
      end
      rows = order.map { |k| agg[k] }
      next if rows.empty?
      rows.each { |r| r["chance"] = (total > 0) ? (r["chance"] * 100.0 / total).round : 0 }
      ret[names[type]] = rows.sort_by { |r| -r["chance"] }
    end
    ret
  end

  def self.export_static
    # region maps
    regions = []
    cols = nil; rows = nil
    townmap = (load_data("Data/townmap.dat") rescue nil) || []
    townmap.each_with_index do |r, i|
      if !r
        regions.push(nil)
        next
      end
      rname = (pbGetMessage(MessageTypes::RegionNames, i) rescue nil)
      rname = r[0] if rname.nil? || rname.to_s.empty?
      rname = "Region " + (i + 1).to_s if rname.nil? || rname.to_s.empty?
      img = r[1].to_s
      img += ".png" if img !~ /\.(png|jpg|bmp)$/i
      img = "Graphics/Pictures/" + img
      size = png_size(img) || [512, 384]
      points = (r[2] || []).map do |p|
        pname = (pbGetMessageFromHash(MessageTypes::PlaceNames, p[2]) rescue nil)
        pname = p[2] if pname.nil? || pname.to_s.empty?
        poi = nil
        if p[3] && !p[3].to_s.empty?
          poi = (pbGetMessageFromHash(MessageTypes::PlaceDescriptions, p[3]) rescue nil)
          poi = p[3] if poi.nil? || poi.to_s.empty?
        end
        { "x" => p[0], "y" => p[1], "name" => pname, "poi" => poi, "switch" => p[7] }
      end
      cols ||= size[0] / SQUARE
      rows ||= size[1] / SQUARE
      regions.push({ "name" => rname, "image" => img, "points" => points,
                     "w" => size[0], "h" => size[1], "cols" => size[0] / SQUARE, "rows" => size[1] / SQUARE })
    end
    # where each map is on the town map
    maps = {}
    meta = pbLoadMetadata || []
    meta.each_with_index do |m, id|
      next if id == 0 || !m.is_a?(Array)
      pos = m[MetadataMapPosition]
      next if !pos
      maps[id.to_s] = {
        "name" => (pbGetMapNameFromId(id) rescue id.to_s),
        "pos"  => pos,
        "size" => m[MetadataMapSize]
      }
    end
    # encounters
    encounters = {}
    species = {}
    data = (load_data("Data/encounters.dat") rescue nil)
    if data.is_a?(Hash)
      data.keys.sort.each do |map_id|
        entry = data[map_id]
        next if !entry.is_a?(Array)
        tbl = encounter_table(entry[1])
        next if tbl.empty?
        name = (pbGetMapNameFromId(map_id) rescue map_id.to_s)
        encounters[map_id.to_s] = { "name" => name, "types" => tbl }
        maps[map_id.to_s] ||= { "name" => name, "pos" => nil, "size" => nil }
        tbl.each_value do |list|
          list.each do |r|
            n = r.delete("_n")
            species[r["sp"]] ||= (species_info(n) rescue { "id" => r["sp"], "base" => r["sp"], "name" => r["sp"] })
          end
        end
      end
    end
    write_file(STATIC_FILE, json({
      "version"     => 1,
      "game_id"     => GAME_ID,
      "game"        => GAME_NAME,
      "features"    => FEATURES,
      "square"      => SQUARE,
      "cols"        => cols || 32,
      "rows"        => rows || 24,
      "regions"     => regions,
      "maps"        => maps,
      "encounters"  => encounters,
      "species"     => species,
      "player_icon" => player_icon,
      "generated"   => Time.now.to_i
    }))
    @static_done = true
  end

  # head icon on the town map
  def self.player_icon
    tt = ($Trainer.trainertype rescue 0) || 0
    outfit = ($Trainer.outfit rescue 0) || 0
    [sprintf("Graphics/Pictures/mapPlayer%03d_%d.png", tt, outfit),
     sprintf("Graphics/Pictures/mapPlayer%03d.png", tt),
     "Graphics/Pictures/mapPlayer000.png"].each { |p| return p if file?(p) }
    nil
  end

  def self.town_map_pos(map_id)
    pos = pbGetMetadata(map_id, MetadataMapPosition)
    return nil if !pos
    x = pos[1]; y = pos[2]
    if map_id == $game_map.map_id
      size = pbGetMetadata(map_id, MetadataMapSize)
      if size && size[0] && size[0] > 0
        sqw = size[0]
        sqh = (size[1].to_s.length * 1.0 / size[0]).ceil
        x += ($game_player.x * sqw / $game_map.width).floor if sqw > 1
        y += ($game_player.y * sqh / $game_map.height).floor if sqh > 1
      end
    end
    { "region" => pos[0], "x" => x, "y" => y }
  end

  # same choice as PokemonEncounters#pbEncounterType
  def self.active_types
    enc = $PokemonEncounters
    return [] if !enc
    ret = []
    if enc.isGrass?
      time = pbGetTimeNow
      t = EncounterTypes::Land
      t = EncounterTypes::LandNight if enc.hasEncounter?(EncounterTypes::LandNight) && PBDayNight.isNight?(time)
      t = EncounterTypes::LandDay if enc.hasEncounter?(EncounterTypes::LandDay) && PBDayNight.isDay?(time)
      t = EncounterTypes::LandMorning if enc.hasEncounter?(EncounterTypes::LandMorning) && PBDayNight.isMorning?(time)
      ret.push(EncounterTypes::Names[t]) if enc.hasEncounter?(t)
    end
    ret.push("Cave") if enc.isCave?
    ret.push("Water") if enc.isWater?
    ret
  rescue
    []
  end

  # m is a PBMove (party, box) or PokeBattle_Move (battle)
  def self.move_info(m)
    id = m.id
    data = (PBMoveData.new(id) rescue nil)
    {
      "name"  => move_name(id),
      "type"  => type_name(data ? data.type : (m.type rescue 0)),
      "cat"   => (data ? (CATEGORIES[data.category] || "") : ""),
      "power" => (data ? data.basedamage : 0),
      "acc"   => (data ? data.accuracy : 0),
      "pp"    => (m.pp rescue 0),
      "maxpp" => (m.totalpp rescue 0),
      "desc"  => (pbGetMessage(MessageTypes::MoveDescriptions, id) rescue "")
    }
  end

  def self.real_moves(list)
    (list || []).select { |m| m && m.id && m.id > 0 }
  end

  def self.bag_info
    bag = $PokemonBag
    return [] if !bag
    names = (pbPocketNames rescue [])
    out = []
    (bag.pockets || []).each_with_index do |pocket, i|
      next if i == 0 || !pocket
      items = pocket.map do |slot|
        { "id" => iid(slot[0]), "name" => item_name(slot[0]), "qty" => slot[1], "icon" => item_icon(slot[0]) }
      end
      out.push({ "name" => names[i] || ("Pocket " + i.to_s), "items" => items })
    end
    out
  end

  # 4 = normal damage
  def self.effectiveness(atk, types)
    PBTypes.getCombinedEffectiveness(atk, types[0], types[1], types[2]) / 4.0
  end

  def self.type_chart(types)
    weak = {}; resist = {}; immune = []
    for t in 0..PBTypes.maxValue
      next if (PBTypes.isPseudoType?(t) rescue false)
      next if !const_map(PBTypes)[t]
      mult = (effectiveness(t, types) rescue nil)
      next if mult.nil?
      if mult == 0 then immune.push(type_name(t))
      elsif mult > 1 then weak[type_name(t)] = mult
      elsif mult < 1 then resist[type_name(t)] = mult
      end
    end
    { "weak" => weak, "resist" => resist, "immune" => immune }
  end

  def self.battler_types(b)
    ill = (b.effects[PBEffects::Illusion] rescue nil)
    list = ill ? [ill.type1, ill.type2] : [b.type1, b.type2, b.type3]
    list.compact.select { |t| t >= 0 }.uniq
  end

  def self.battle_info(battle)
    return nil if !battle
    battlers = battle.battlers || []
    live = battlers.select { |b| b && b.pokemon && !b.isFainted? }
    foes = []; mine = []
    live.each do |b|
      ill = (b.effects[PBEffects::Illusion] rescue nil)
      shown = ill || b.pokemon
      types = battler_types(b)
      sp = shown.species
      entry = {
        "index"   => b.index,
        "sp"      => sid(sp),
        "name"    => b.name,
        "level"   => b.level,
        "hp"      => b.hp,
        "totalhp" => b.totalhp,
        "status"  => status_name(b.status),
        "types"   => types.map { |t| type_name(t) },
        "icon"    => mon_icon(shown, ill ? nil : (b.form rescue nil)),
        "owned"   => (($Trainer.owned[sp] ? true : false) rescue false)
      }
      if battle.pbIsOpposing?(b.index)
        entry["chart"] = type_chart(types)
        foes.push(entry)
      else
        entry["moves"] = real_moves(b.moves).map do |m|
          mi = move_info(m)
          mi["vs"] = {}
          live.each do |f|
            next if !battle.pbIsOpposing?(f.index)
            v = (effectiveness(m.type, battler_types(f)) rescue nil)
            mi["vs"][f.index.to_s] = v || 1
          end
          mi
        end
        mine.push(entry)
      end
    end
    ret = { "wild" => !battle.opponent, "foes" => foes, "mine" => mine }
    DualScreenBattle.enrich(battle, ret) if defined?(DualScreenBattle)
    ret
  end

  def self.exp_pct(pkmn)
    gr = pkmn.growthrate
    lv = pkmn.level
    return 100 if lv >= PBExperience::MAXLEVEL
    lo = PBExperience.pbGetStartExperience(lv, gr)
    hi = PBExperience.pbGetStartExperience(lv + 1, gr)
    hi > lo ? ((pkmn.exp - lo) * 100.0 / (hi - lo)).round : 100
  rescue
    nil
  end

  # all the info about one Pokemon (party and PC)
  def self.mon_info(pkmn)
    item = pkmn.item || 0
    {
      "moves"     => real_moves(pkmn.moves).map { |m| move_info(m) },
      "ability"   => (PBAbilities.getName(pkmn.ability) rescue nil),
      "nature"    => (PBNatures.getName(pkmn.nature) rescue nil),
      "stats"     => ([pkmn.totalhp, pkmn.attack, pkmn.defense, pkmn.spatk, pkmn.spdef, pkmn.speed] rescue []),
      "exp"       => exp_pct(pkmn),
      "name"      => pkmn.name,
      "species"   => species_name(pkmn.species),
      "level"     => pkmn.level,
      "hp"        => pkmn.hp,
      "totalhp"   => pkmn.totalhp,
      "status"    => status_name(pkmn.status),
      "shiny"     => ((pkmn.isShiny? ? true : false) rescue false),
      "egg"       => pkmn.egg?,
      "item"      => (item > 0 ? item_name(item) : nil),
      "types"     => ([pkmn.type1, pkmn.type2].uniq.map { |t| type_name(t) } rescue []),
      "icon"      => mon_icon(pkmn),
      "evo"       => (evo_info(pkmn) rescue []),
      "pid"       => pkmn.personalID,
      "everstone" => ((isConst?(item, PBItems, :EVERSTONE)) rescue false)
    }
  end

  # How it can evolve and whether it can right now. The two pbMiniCheckEvolution
  # methods don't change anything, so those are safe to call.
  ITEM_EVOS  = ["Item", "ItemMale", "ItemFemale"]
  TRADE_EVOS = ["Trade", "TradeItem", "TradeSpecies"]

  def self.evo_info(pkmn)
    return [] if !pkmn || pkmn.egg?
    ret = []
    pbGetEvolvedFormData(pkmn.species).each do |evo|
      method = evo[0]; param = evo[1]; to = evo[2]
      next if !to || to <= 0
      mname = PBEvolution::EVONAMES[method] || method.to_s
      ptype = PBEvolution::EVOPARAM[method] || 0
      h = {
        "to"     => species_name(to),
        "icon"   => species_icon(to),
        "owned"  => (($Trainer.owned[to] ? true : false) rescue false),
        "method" => mname,
        "min"    => 0
      }
      case ptype
      when 2
        h["param"] = item_name(param)
        h["item_id"] = iid(param)
        h["item_icon"] = item_icon(param)
        h["have"] = (($PokemonBag.pbQuantity(param) > 0) rescue false)
      when 3 then h["param"] = move_name(param)
      when 4 then h["param"] = species_name(param)
      when 5 then h["param"] = type_name(param)
      when 1 then h["param"] = (mname == "Location" ? (pbGetMapNameFromId(param) rescue param) : param)
      else h["param"] = nil
      end
      if ITEM_EVOS.include?(mname)
        h["when"]  = "item"
        h["ready"] = ((pbMiniCheckEvolutionItem(pkmn, method, param, to, param) > 0) rescue false)
      elsif TRADE_EVOS.include?(mname)
        h["when"] = "trade"
      else
        h["when"]  = "levelup"
        h["ready"] = ((pbMiniCheckEvolution(pkmn, method, param, to) > 0) rescue false)
      end
      h["happiness"] = pkmn.happiness if mname =~ /^Happiness/
      ret.push(h)
    end
    ret
  end

  def self.dex_lists
    seen = []; owned = []
    for i in 1..PBSpecies.maxValue
      seen.push(sid(i)) if $Trainer.seen[i]
      owned.push(sid(i)) if $Trainer.owned[i]
    end
    [seen, owned]
  end

  def self.party_info
    ($Trainer.party || []).map do |pk|
      h = mon_info(pk)
      (h.update(DualScreenCheats.editor_fields(pk)) rescue nil) if defined?(DualScreenCheats)
      h
    end
  end

  # only cheap things here, this gets compared all the time
  def self.signature
    p = $game_player
    party = ($Trainer.party || []).map do |k|
      [k.species, k.exp, k.hp, k.status, k.eggsteps, k.item, k.name,
       (k.moves || []).map { |m| m ? [m.id, m.pp] : nil }]
    end
    seen = 0; owned = 0
    for i in 1..PBSpecies.maxValue
      seen += 1 if $Trainer.seen[i]
      owned += 1 if $Trainer.owned[i]
    end
    bag = ($PokemonBag.instance_variable_get("@pockets") rescue nil)
    bag = bag ? bag.map { |pk| pk ? pk.map { |s| s ? [s[0], s[1]] : nil } : nil } : nil
    [$game_map.map_id, p.x, p.y, ($PokemonGlobal.surfing rescue false), party,
     seen, owned, active_types, ($Trainer.badges.dup rescue nil), $Trainer.money, bag]
  end

  def self.export_state(battle = nil)
    seen, owned = dex_lists
    map_id = $game_map.map_id
    write_file(STATE_FILE, json({
      "game_id"  => GAME_ID,
      "game"     => GAME_NAME,
      "features" => FEATURES,
      "t"        => Time.now.to_f,
      "battle"   => battle_info(battle),
      "rebattle" => (defined?(DualScreenRebattle) ? DualScreenRebattle.state : nil),
      "bag_use"  => (defined?(DualScreenItems) ? DualScreenItems.state : nil),
      "bag"      => bag_info,
      "map"      => {
        "id"   => map_id,
        "name" => (pbGetMapNameFromId(map_id) rescue map_id.to_s),
        "pos"  => (town_map_pos(map_id) rescue nil),
        "x"    => $game_player.x, "y" => $game_player.y,
        "w"    => $game_map.width, "h" => $game_map.height
      },
      "surfing"  => (($PokemonGlobal.surfing ? true : false) rescue false),
      "active"   => active_types,
      "night"    => ((PBDayNight.isNight?(pbGetTimeNow) ? true : false) rescue false),
      "party"    => party_info,
      "seen"     => seen,
      "owned"    => owned,
      "player"   => {
        "name"       => $Trainer.name,
        "badges"     => ($Trainer.numbadges rescue 0),
        "badge_list" => (($Trainer.badges || []).map { |b| b ? true : false } rescue []),
        "money"      => ($Trainer.money rescue 0),
        "playtime"   => (Graphics.frame_count / Graphics.frame_rate rescue 0),
        "repel"      => ($PokemonGlobal.repel rescue 0),
        "region"     => (pbGetCurrentRegion(0) rescue 0)
      }
    }))
  end

  # Writing files is slow on Android and makes the game stutter, so only do it after
  # standing still for a bit.
  def self.track_idle
    p = $game_player
    moving = p && (p.moving? || (p.jumping? rescue false) || ($game_temp.player_transferring rescue false))
    @still = moving ? 0 : @still + 1
    @idle_fc = Graphics.frame_count
  end

  # battles and menus have their own loop, so the map isn't updated then
  def self.idle?
    @still >= IDLE_FRAMES || Graphics.frame_count - (@idle_fc || 0) > 3
  end

  def self.update
    return if !$game_map || !$game_player || !$Trainer || !$PokemonBag
    @frame += 1
    return if @frame % CHECK_FRAMES != 0
    return if !idle?
    export_static if !@static_done
    sig = signature
    return if sig == @last_sig
    @last_sig = sig
    export_state
  rescue Exception => e
    raise e if fatal?(e)
    log_error(e)
    @last_sig = sig
  end

  def self.force
    @last_sig = nil
  end

  def self.battle_update(battle)
    return if !$Trainer || !$game_map
    return if !BATTLE_CLASSES.include?(battle.class.name)
    export_state(battle)
    @last_sig = nil
  rescue Exception => e
    raise e if fatal?(e)
    log_error(e)
  end

  # alive.txt is refreshed every 2 seconds so the app knows the game is running. Not
  # while walking, that would stutter.
  def self.heartbeat
    now = Time.now.to_f
    return if now - @alive_at < 2.0
    return if $scene.is_a?(Scene_Map) && !idle?
    @alive_at = now
    Dir.mkdir(DIR) rescue nil
    File.open(DIR + "/alive.txt", "wb") { |f| f.write(now.to_i.to_s) }
  rescue
  end
end

# While the PC box is open, pc.json has the current box and the Pokemon under the
# cursor. {"open":false} when you leave.
module DualScreenPC
  FILE  = DualScreenExport::DIR + "/pc.json"
  DELAY = 6   # frames the cursor must rest before writing

  @scene = nil
  @dirty_at = nil
  @sel = 0
  @in_party = false

  def self.opened(scene)
    @scene = scene
    @sel = 0
    @in_party = false
    @dirty_at = Graphics.frame_count - DELAY
  end

  def self.hover(scene, selection, party)
    @scene = scene
    @sel = selection
    @in_party = !party.nil?
    @dirty_at = Graphics.frame_count
  end

  def self.open?; !@scene.nil?; end

  def self.closed
    return if !@scene
    @scene = nil
    @dirty_at = nil
    write({ "open" => false, "t" => Time.now.to_f })
  end

  def self.flush
    return if !@scene || !@dirty_at
    return if Graphics.frame_count - @dirty_at < DELAY
    @dirty_at = nil
    write(build)
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end

  def self.mini(pkmn)
    return nil if !pkmn
    {
      "name"      => (pkmn.egg? ? "Egg" : pkmn.name),
      "level"     => pkmn.level,
      "icon"      => DualScreenExport.mon_icon(pkmn),
      "shiny"     => ((pkmn.isShiny? ? true : false) rescue false),
      "egg"       => pkmn.egg?,
      "types"     => ([pkmn.type1, pkmn.type2].uniq.map { |t| DualScreenExport.type_name(t) } rescue []),
      "evo_ready" => ((DualScreenExport.evo_info(pkmn).any? { |e| e["ready"] && e["when"] == "levelup" }) rescue false)
    }
  end

  def self.full(pkmn)
    return nil if !pkmn
    h = DualScreenExport.mon_info(pkmn)
    (h.update(DualScreenCheats.editor_fields(pkmn)) rescue nil) if defined?(DualScreenCheats)
    h["happiness"] ||= pkmn.happiness
    h
  end

  def self.build
    storage = @scene.instance_variable_get("@storage")
    screen  = @scene.instance_variable_get("@screen")
    held    = (screen.pbHeldPokemon rescue nil)
    box     = storage.currentBox
    sel     = @sel.to_i
    pkmn = held
    pkmn ||= (@in_party ? storage.party[sel] : storage[box, sel]) if sel >= 0
    {
      "open"     => true,
      "t"        => Time.now.to_f,
      "box"      => box,
      "boxes"    => storage.maxBoxes,
      "box_name" => (storage[box].name rescue "Box " + (box + 1).to_s),
      "mons"     => (0...storage.maxPokemon(box)).map { |i| mini(storage[box, i]) },
      "in_party" => @in_party,
      "sel"      => sel,
      "held"     => !held.nil?,
      "mon"      => full(pkmn)
    }
  end

  def self.write(obj)
    DualScreenExport.write_file(FILE, DualScreenExport.json(obj))
  end
end

# Cheats and the editor. The app writes cmd.json, we answer in cmd_result.json.
# Only runs on the overworld, never in battles, menus or online screens.
module DualScreenCheats
  CMD_FILE    = DualScreenExport::DIR + "/cmd.json"
  RESULT_FILE = DualScreenExport::DIR + "/cmd_result.json"
  EDITOR_FILE = DualScreenExport::DIR + "/editor.json"
  PERF_FILE   = DualScreenExport::DIR + "/perf.json"
  # The app has [HP, Atk, Def, SpAtk, SpDef, Speed], v16 has
  # [HP, Atk, Def, Speed, SpAtk, SpDef]. App index -> v16 index:
  UI2V = [0, 1, 2, 4, 5, 3]
  # +10% on stat (n/5)+1, -10% on (n%5)+1
  NATURE_STATS = ["ATTACK", "DEFENSE", "SPEED", "SPECIAL_ATTACK", "SPECIAL_DEFENSE"]

  @frame = 0
  @force_species = nil   # "next wild Pokemon" cheat (session only, not saved)
  @force_shiny = false
  @editor_done = false
  @fps_frames = 0
  @fps_t = nil

  def self.force_species; @force_species; end
  def self.force_shiny; @force_shiny; end

  # small JSON parser, str[i, 1] works in every Ruby
  def self.parse_json(str)
    @s = DualScreenExport.bin(str); @i = 0
    j_value
  end

  def self.ch; @s[@i, 1]; end

  def self.j_ws
    @i += 1 while @i < @s.length && " \t\r\n".include?(ch)
  end

  def self.j_value
    j_ws
    c = ch
    case c
    when "{"
      @i += 1; h = {}; j_ws
      if ch == "}" then @i += 1; return h; end
      loop do
        j_ws; k = j_string; j_ws; @i += 1   # ':'
        h[k] = j_value; j_ws
        if ch == "," then @i += 1 else @i += 1; break end
        break if @i >= @s.length
      end
      h
    when "["
      @i += 1; a = []; j_ws
      if ch == "]" then @i += 1; return a; end
      loop do
        a.push(j_value); j_ws
        if ch == "," then @i += 1 else @i += 1; break end
        break if @i >= @s.length
      end
      a
    when "\"" then j_string
    when "t" then @i += 4; true
    when "f" then @i += 5; false
    when "n" then @i += 4; nil
    else
      st = @i
      @i += 1 while @i < @s.length && "+-0123456789.eE".include?(ch)
      num = @s[st...@i]
      raise "bad json" if num.empty?
      (num.include?(".") || num.include?("e") || num.include?("E")) ? num.to_f : num.to_i
    end
  end

  def self.j_string
    @i += 1   # opening quote
    parts = []
    while @i < @s.length
      c = ch
      if c == "\""
        @i += 1; break
      elsif c == "\\"
        n = @s[@i + 1, 1]
        case n
        when "n" then parts.push("\n")
        when "t" then parts.push("\t")
        when "r" then parts.push("\r")
        when "u"
          parts.push(DualScreenExport.bin([@s[@i + 2, 4].to_i(16)].pack("U")))
          @i += 4
        else parts.push(n)
        end
        @i += 2
      else
        parts.push(c); @i += 1
      end
    end
    out = DualScreenExport.bin(parts.join)
    out.force_encoding("UTF-8") if out.respond_to?(:force_encoding)
    out
  end

  # lists for the editor, once per session
  def self.cmap(mod); DualScreenExport.const_map(mod); end

  def self.export_editor
    x = DualScreenExport
    species = []
    for sp in 1..PBSpecies.maxValue
      next if !cmap(PBSpecies)[sp]
      species.push(x.species_info(sp))
    end
    moves = []
    for mv in 1..PBMoves.maxValue
      next if !cmap(PBMoves)[mv]
      d = (PBMoveData.new(mv) rescue nil)
      next if !d
      moves.push({ "id" => x.mid(mv), "name" => x.move_name(mv), "type" => x.type_name(d.type),
                   "cat" => x::CATEGORIES[d.category] || "", "power" => d.basedamage,
                   "acc" => d.accuracy, "pp" => d.totalpp })
    end
    items = []
    for it in 1..PBItems.maxValue
      next if !cmap(PBItems)[it] || !$ItemData[it]
      name = x.item_name(it)
      next if name.nil? || name.to_s.empty?
      h = { "id" => x.iid(it), "name" => name, "pocket" => (pbGetPocket(it) rescue 1),
            "icon" => x.item_icon(it) }
      (h.update(item_use_info(it)) rescue nil)
      items.push(h)
    end
    natures = []
    for n in 0..PBNatures.maxValue
      up = n / 5; dn = n % 5
      natures.push({ "id" => cmap(PBNatures)[n] || n.to_s, "name" => PBNatures.getName(n),
                     "up" => (up != dn ? NATURE_STATS[up] : nil), "down" => (up != dn ? NATURE_STATS[dn] : nil) })
    end
    DualScreenExport.write_file(EDITOR_FILE, DualScreenExport.json({
      "game_id" => DualScreenExport::GAME_ID,
      "species" => species, "moves" => moves, "items" => items, "natures" => natures,
      "pockets" => (pbPocketNames rescue []), "generated" => Time.now.to_i
    }))
    @editor_done = true
  end

  # species -> moves, tm.dat has it the other way around
  def self.tm_moves(sp)
    if !@tm
      @tm = {}
      data = (load_data("Data/tm.dat") rescue nil) || []
      data.each_with_index do |list, mv|
        next if !list
        list.each { |s| (@tm[s] ||= []).push(mv) }
      end
    end
    @tm[sp] || []
  end

  # extra fields for the editor
  def self.editor_fields(pkmn)
    x = DualScreenExport
    abil = []
    begin
      list = pkmn.getAbilityList
      list[0].each_with_index do |a, k|
        abil.push({ "id" => (cmap(PBAbilities)[a] || a.to_s), "name" => PBAbilities.getName(a), "index" => list[1][k] })
      end
    rescue
    end
    learn = []
    begin
      pkmn.getMoveList.each { |m| learn.push(x.mid(m[1])) }
      tm_moves(pkmn.species).each { |m| learn.push(x.mid(m)) }
    rescue
    end
    item = pkmn.item || 0
    ret = {
      "sid"           => x.sid(pkmn.species),
      "form"          => (pkmn.form rescue 0),
      "nature_id"     => (cmap(PBNatures)[pkmn.nature] rescue nil),
      "ability_index" => (pkmn.abilityIndex rescue 0),
      "abilities"     => abil,
      "item_id"       => (item > 0 ? x.iid(item) : nil),
      "move_ids"      => x.real_moves(pkmn.moves).map { |m| x.mid(m.id) },
      "iv"            => UI2V.map { |k| (pkmn.iv[k] rescue 0) },
      "ev"            => UI2V.map { |k| (pkmn.ev[k] rescue 0) },
      "gender"        => (pkmn.gender rescue 2),
      "happiness"     => pkmn.happiness,
      "learnset"      => learn.uniq
    }
    (ret.update(field_fields(pkmn)) rescue nil)
    ret
  end

  def self.clamp(v, lo, hi)
    v = v.to_i
    v = lo if v < lo
    v = hi if v > hi
    v
  end

  def self.species_id(name)
    sp = DualScreenExport.const_id(PBSpecies, name)
    raise "Unknown species" if sp <= 0 || sp > PBSpecies.maxValue
    sp
  end

  def self.run(cmd)
    x = DualScreenExport
    op = cmd["op"]
    case op
    when "rebattle", "grow"
      raise "The rebattle plugin is not installed" if !defined?(DualScreenRebattle)
      DualScreenRebattle.command(cmd)
    when "battle_use", "bag_use", "bag_give", "bag_take"
      raise "The bag plugin is not installed" if !defined?(DualScreenItems)
      DualScreenItems.command(cmd)
    when "money"
      $Trainer.money = cmd["value"].to_i
      "Money set to " + $Trainer.money.to_s
    when "item"
      it = x.const_id(PBItems, cmd["id"]); qty = cmd["qty"].to_i
      raise "Unknown item" if it <= 0 || !$ItemData[it]
      if qty >= 0
        $PokemonBag.pbStoreItem(it, qty) ? "Added " + qty.to_s + "x " + x.item_name(it) : "Bag is full"
      else
        $PokemonBag.pbDeleteItem(it, -qty) ? "Removed " + (-qty).to_s + "x " + x.item_name(it) : "Not enough in the bag"
      end
    when "heal"
      $Trainer.party.each { |p| p.heal if p && !p.egg? }
      "Party fully healed"
    when "rare_candy_all"
      lvl = clamp(cmd["level"], 1, PBExperience::MAXLEVEL)
      $Trainer.party.each do |p|
        next if !p || p.egg?
        if p.level < lvl
          p.level = lvl
          p.calcStats
        end
      end
      "Party raised to at least level " + lvl.to_s
    when "repel"
      $PokemonGlobal.repel = clamp(cmd["steps"], 0, 99999)
      $PokemonGlobal.repel > 0 ? "Repel active: " + $PokemonGlobal.repel.to_s + " steps" : "Repel off"
    when "noclip"
      $game_player.through = cmd["on"] ? true : false
      $game_player.through ? "Walk through walls ON" : "Walk through walls OFF"
    when "next_encounter"
      sp = cmd["species"]
      @force_species = (sp && !sp.to_s.empty?) ? species_id(sp) : nil
      @force_shiny = cmd["shiny"] ? true : false
      (@force_species ? "Wild Pokemon: " + x.species_name(@force_species) : "Wild Pokemon: normal") + (@force_shiny ? " (shiny)" : "")
    when "pkmn_add"
      sp = species_id(cmd["species"])
      pk = PokeBattle_Pokemon.new(sp, clamp(cmd["level"], 1, PBExperience::MAXLEVEL), $Trainer)
      pk.makeShiny if cmd["shiny"]
      pk.calcStats
      raise "No space left (party and boxes are full)" if !pbAddPokemonSilent(pk)
      pk.name + " added" + ($Trainer.party.include?(pk) ? "" : " (sent to the PC)")
    when "pkmn_edit"
      edit($Trainer.party[cmd["slot"].to_i], cmd["fields"] || {})
    when "sort_boxes"
      sort_boxes(cmd["by"].to_s, cmd["reverse"] ? true : false)
    else
      ret = respond_to?(:field_run) ? field_run(op, cmd) : nil   # DualScreenField.rb
      raise "Not available in Uranium: " + op.to_s if ret.nil?
      ret
    end
  end

  def self.edit(pk, f)
    x = DualScreenExport
    raise "No Pokemon in that slot" if !pk
    raise "Eggs can't be edited" if pk.egg? && !f.has_key?("heal")
    if f["species"] && f["species"].to_s != x.sid(pk.species)
      sp = species_id(f["species"].to_s.sub(/_\d+$/, ""))
      rename = (pk.name == x.species_name(pk.species))
      pk.species = sp
      (pk.formNoCall = 0) rescue nil
      pk.name = x.species_name(sp) if rename
      $Trainer.seen[sp] = true
      $Trainer.owned[sp] = true
    end
    pk.level = clamp(f["level"], 1, PBExperience::MAXLEVEL) if f["level"]
    if f["nature"]
      n = x.const_id(PBNatures, f["nature"])
      pk.setNature(n) if n >= 0 && n <= PBNatures.maxValue && cmap(PBNatures)[n]
    end
    pk.setAbility(f["ability_index"].to_i) if f.has_key?("ability_index") && !f["ability_index"].nil?
    if f.has_key?("item")
      it = f["item"].to_s.empty? ? 0 : x.const_id(PBItems, f["item"])
      raise "Unknown item" if it < 0 || (it > 0 && !$ItemData[it])
      pk.setItem(it)
    end
    if f.has_key?("shiny")
      f["shiny"] ? pk.makeShiny : pk.makeNotShiny
    end
    pk.happiness = clamp(f["happiness"], 0, 255) if f["happiness"]
    pk.name = f["name"] if f["name"] && !f["name"].to_s.empty?
    pk.setGender(f["gender"].to_i) if f.has_key?("gender") && (f["gender"] == 0 || f["gender"] == 1)
    if f["iv"].is_a?(Array)
      UI2V.each_with_index { |k, i| pk.iv[k] = clamp(f["iv"][i], 0, 31) if !f["iv"][i].nil? }
    end
    if f["ev"].is_a?(Array)
      UI2V.each_with_index { |k, i| pk.ev[k] = clamp(f["ev"][i], 0, 252) if !f["ev"][i].nil? }
    end
    if f["moves"].is_a?(Array)
      ids = f["moves"].map { |m| x.const_id(PBMoves, m) }.select { |m| m > 0 }.uniq[0, 4]
      if !ids.empty?
        pk.pbDeleteAllMoves
        ids.each { |m| pk.pbLearnMove(m) }
      end
    end
    pk.calcStats
    pk.heal if f["heal"]
    pk.name + " updated"
  end

  # Sorts everything in the PC, starting at box 1. Eggs go last, the party stays put.
  def self.sort_boxes(by, reverse)
    st = $PokemonStorage
    raise "No PC storage" if !st
    slots = []
    (0...st.maxBoxes).each { |b| (0...st.maxPokemon(b)).each { |i| slots.push([b, i]) } }
    mons = slots.map { |s| st[s[0], s[1]] }.compact
    raise "Your boxes are empty" if mons.empty?
    order = {}
    mons.each_with_index { |p, k| order[p.object_id] = k }
    eggs = mons.select { |p| p.egg? }
    rest = mons.reject { |p| p.egg? }
    rest = rest.sort_by do |p|
      base = [p.species, (p.form rescue 0), -p.level]
      (by == "type" ? [p.type1] + base : base) + [order[p.object_id]]
    end
    rest.reverse! if reverse
    sorted = rest + eggs
    raise "Sort check failed, nothing changed" if sorted.length != mons.length
    slots.each_with_index { |s, k| st[s[0], s[1]] = sorted[k] }
    after = slots.map { |s| st[s[0], s[1]] }.compact.length
    raise "Sort check failed (" + after.to_s + "/" + mons.length.to_s + ")" if after != mons.length
    last_box = slots[mons.length - 1][0] + 1
    "Sorted " + mons.length.to_s + " Pokemon by " + (by == "type" ? "type" : "Pokedex number") +
      (reverse ? " (reversed)" : "") + " into box 1" + (last_box > 1 ? "-" + last_box.to_s : "")
  end

  # an event or message is busy
  def self.busy?
    pbMapInterpreterRunning? || $game_temp.message_window_showing || $game_player.move_route_forcing
  rescue
    false
  end

  def self.parse_cmds(text)
    data = (parse_json(text) rescue nil)
    (data.is_a?(Array) ? data : [data]).select { |c| c.is_a?(Hash) }
  end

  # moves cmd.json out of the way and returns what was in it (nil = nothing)
  def self.take_cmd_file
    work = CMD_FILE + ".work"
    (File.delete(work) if File.exist?(work)) rescue nil
    File.rename(CMD_FILE, work)
    t = File.open(work, "rb") { |f| f.read }
    File.delete(work) rescue nil
    t
  rescue
    (File.delete(CMD_FILE) rescue nil)
    nil
  end

  # opens a screen or shows a message
  def self.ui_op?(c)
    defined?(UI_OPS) && UI_OPS.include?(c["op"]) ? true : false
  end

  def self.process_commands
    return false if !File.exist?(CMD_FILE)
    text = File.open(CMD_FILE, "rb") { |f| f.read }
    cmds = parse_cmds(text)
    return false if cmds.any? { |c| ui_op?(c) } && busy?   # stays in cmd.json for later
    # rename first, then read again: the app may have added commands in the meantime
    newer = take_cmd_file
    cmds = parse_cmds(newer) if newer && newer != text
    results = []
    done = {}
    cmds.each do |c|
      if ui_op?(c)     # double tap = same command twice
        key = [c["op"], c["pid"], c["item"]]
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
    (pbPlayDecisionSE rescue nil)
    DualScreenExport.write_file(RESULT_FILE, DualScreenExport.json({ "t" => Time.now.to_f, "results" => results }))
    DualScreenExport.force
    true
  end

  # While the PC is open the map doesn't run. "Open PC" would then open it again as soon
  # as you leave, so answer that one here. The rest waits.
  def self.pc_tick
    return if !File.exist?(CMD_FILE)
    text = File.open(CMD_FILE, "rb") { |f| f.read }
    return if !text.include?("pc_open") && !text.include?("pc_items")
    cmds = parse_cmds(take_cmd_file || text)
    drop, rest = cmds.partition { |c| ["pc_open", "pc_items"].include?(c["op"]) }
    if !rest.empty? && !File.exist?(CMD_FILE)
      DualScreenExport.write_file(CMD_FILE, DualScreenExport.json(rest))
    end
    results = drop.map { |c| { "id" => c["id"], "ok" => false, "msg" => "The PC is already open" } }
    DualScreenExport.write_file(RESULT_FILE, DualScreenExport.json({ "t" => Time.now.to_f, "results" => results }))
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end

  # one real frame was drawn (fewer than frame_count when the game runs faster)
  def self.frame_drawn; @drawn = (@drawn || 0) + 1; end

  def self.update
    @frame += 1
    now = Time.now.to_f
    @fps_t ||= now
    @fps_fc ||= (@drawn || 0)
    @fps_frames += 1
    if now - @fps_t >= 2.0 && DualScreenExport.idle?
      dt = now - @fps_t
      DualScreenExport.write_file(PERF_FILE, DualScreenExport.json({
        "fps" => ((@drawn || 0) - @fps_fc) / dt, "logic" => @fps_frames / dt,
        "target" => Graphics.frame_rate, "speed" => ($GameSpeed || 1), "t" => Time.now.to_f }))
      @fps_t = now; @fps_frames = 0; @fps_fc = (@drawn || 0)
    end
    return if @frame % 20 != 0
    return if !DualScreenExport.idle?
    return if !$Trainer || !$PokemonBag || !$game_player
    export_editor if !@editor_done
    field_tick if respond_to?(:field_tick)
    process_commands
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end
end

# F12 runs the scripts again, so check that we don't alias twice.
class Scene_Map
  unless method_defined?(:__dualscreen_update)
    alias __dualscreen_update update
    def update
      __dualscreen_update
      begin
        DualScreenExport.track_idle
        DualScreenExport.update
        DualScreenCheats.update if $scene.equal?(self)
      rescue Exception => e
        raise e if DualScreenExport.fatal?(e)
        DualScreenExport.log_error(e)
      end
    end
  end
end

begin
  Events.onMapChange += proc { |sender, e| DualScreenExport.force }
rescue Exception => e
  raise e if DualScreenExport.fatal?(e)
  DualScreenExport.log_error(e)
end

# Same helper as in the v19 plugins, for the other files. The block gets (object, original
# method name, args, block). Several files may hook the same method, the last one runs first.
module DualScreenHooks
  @bodies = {}
  @from = {}     # "Class#method" => where each hook was registered

  def self.register(klass_name, meth, &body)
    klass = (Object.const_get(klass_name) rescue nil)
    return if !klass || !(klass.method_defined?(meth) || klass.private_method_defined?(meth))
    list = (@from["#{klass_name}##{meth}"] ||= [])
    at = caller[0].to_s
    list.push(at) if !list.include?(at)     # same line again (F12): replace that one
    n = list.index(at)
    key = "#{klass_name}##{meth}##{n}"
    @bodies[key] = body
    orig = "__dshook#{n > 0 ? n : ''}_#{meth}"
    return if klass.method_defined?(orig) || klass.private_method_defined?(orig)
    klass.class_eval("alias #{orig} #{meth}\n" +
      "def #{meth}(*args, &blk)\n" +
      "  DualScreenHooks.call('#{key}', self, :#{orig}, args, blk)\n" +
      "end")
  end

  def self.call(key, obj, orig, args, blk)
    @bodies[key].call(obj, orig, args, blk)
  end
end

# export every round and when the battle ends. pbCommandPhase is the EliteBattle one
# (0239), that's loaded before this.
class PokeBattle_Battle
  unless method_defined?(:__dualscreen_pbCommandPhase)
    alias __dualscreen_pbCommandPhase pbCommandPhase
    def pbCommandPhase(*args)
      DualScreenExport.battle_update(self)
      __dualscreen_pbCommandPhase(*args)
    end
  end

  unless method_defined?(:__dualscreen_pbEndOfBattle)
    alias __dualscreen_pbEndOfBattle pbEndOfBattle
    def pbEndOfBattle(*args)
      ret = __dualscreen_pbEndOfBattle(*args)
      DualScreenExport.force
      ret
    end
  end
end

# next wild Pokemon: change the species...
class PokemonEncounters
  unless method_defined?(:__dualscreen_pbEncounteredPokemon)
    alias __dualscreen_pbEncounteredPokemon pbEncounteredPokemon
    def pbEncounteredPokemon(*args)
      ret = __dualscreen_pbEncounteredPokemon(*args)
      sp = DualScreenCheats.force_species
      ret = [sp, ret[1]] if ret && sp
      ret = DualScreenCheats.apply_pin(args[0], ret) if DualScreenCheats.respond_to?(:apply_pin)
      ret
    end
  end
end

# ...and make it shiny
begin
  Events.onWildPokemonCreate += proc { |sender, e|
    begin
      pk = e[0]
      pk.makeShiny if pk && DualScreenCheats.force_shiny
    rescue
    end
  }
rescue Exception => e
  raise e if DualScreenExport.fatal?(e)
  DualScreenExport.log_error(e)
end

if defined?(PokemonStorageScene)
  class PokemonStorageScene
    unless method_defined?(:__dualscreen_pbStartBox)
      alias __dualscreen_pbStartBox pbStartBox
      def pbStartBox(*args)
        (DualScreenPC.opened(self) rescue nil)
        __dualscreen_pbStartBox(*args)
      end
    end

    unless method_defined?(:__dualscreen_pbUpdateOverlay)
      alias __dualscreen_pbUpdateOverlay pbUpdateOverlay
      def pbUpdateOverlay(*args)
        (DualScreenPC.hover(self, args[0], args[1]) rescue nil)
        __dualscreen_pbUpdateOverlay(*args)
      end
    end

    unless method_defined?(:__dualscreen_pbCloseBox)
      alias __dualscreen_pbCloseBox pbCloseBox
      def pbCloseBox(*args)
        begin
          __dualscreen_pbCloseBox(*args)
        ensure
          (DualScreenPC.closed rescue nil)
        end
      end
    end
  end
end

module Graphics
  class << self
    if method_defined?(:update) && !method_defined?(:__dualscreen_gfx_update)
      alias __dualscreen_gfx_update update
      def update(*args)
        if $GameSpeed && $GameSpeed > 1 && (DualScreenCheats.skip_frame? rescue false)
          Graphics.frame_count += 1
          return
        end
        __dualscreen_gfx_update(*args)
        drawn = DualScreenCheats.frame_drawn
        DualScreenExport.heartbeat
        if DualScreenPC.open?
          DualScreenPC.flush
          DualScreenCheats.pc_tick if drawn % 20 == 0
        end
        DualScreenBanner.update if defined?(DualScreenBanner)
      end
    end
  end
end

# The app waits for boot.txt to start. Old state and commands are removed, otherwise
# it shows the previous team on the title screen.
begin
  Dir.mkdir(DualScreenExport::DIR) rescue nil
  ["state.json", "cmd.json", "cmd_result.json", "perf.json", "pc.json"].each do |f|
    ds_file = DualScreenExport::DIR + "/" + f
    (File.delete(ds_file) if File.exist?(ds_file)) rescue nil
  end
  File.open(DualScreenExport::DIR + "/boot.txt", "wb") { |f| f.write(Time.now.to_i.to_s) }
rescue
end
