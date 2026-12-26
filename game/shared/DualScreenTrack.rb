# Pokedex data, Nuzlocke tracker and shiny hunt counter.
# Same file for Fire Ash, Infinite Fusion (Kanto + Hoenn) and Uranium. Has to load after
# the companion plugin of the game (export and cheats).
#
# Uranium might run on Ruby 1.8, see DualScreenRebattle.rb.
#
#   dex.json       stats, abilities, evolutions, learnsets and TMs. Built once, a few
#                  species per frame, then cached.
#   hunt.json      encounters per species, game loads (= soft resets), shinies and odds
#   nuzlocke.json  the run of the loaded save: areas, gifts, deaths
#   track.dat      our own memory. The save file is never touched.
module DualScreenTrack
  OLD          = !defined?(GameData)      # Uranium: numbered species and moves
  DIR          = DualScreenExport::DIR
  DEX_FILE     = DIR + "/dex.json"
  HUNT_FILE    = DIR + "/hunt.json"
  NUZ_FILE     = DIR + "/nuzlocke.json"
  DATA_FILE    = DIR + "/track.dat"
  DEX_VERSION  = 1
  DEX_PER_STEP = 40          # species per frame while building dex.json
  MAX_AREA_ENC = 12          # encounters kept per area (enough for the dupes clause)
  MAX_SHINIES  = 60
  GROWTH  = ["Medium", "Erratic", "Fluctuating", "Parabolic", "Fast", "Slow"]    # dexdata.dat
  STATS = [:HP, :ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED]
  RESULT = { 1 => "ko", 2 => "lost", 3 => "ran", 4 => "caught", 5 => "draw" }

  @data       = nil   # { "hunt" => {...}, "nuz" => { save key => run } }
  @dex        = nil   # build state of dex.json
  @dex_done   = false
  @battle     = nil   # the running wild battle: { :entries => {object_id => entry} }
  @frame      = 0
  @hunt_sent  = false
  @nuz_key    = nil   # save key nuzlocke.json was last written for
  @nuz_dirty  = false
  @in_cheat   = false
  @area_cache = {}

  module_function

  def log_error(e); DualScreenExport.log_error(e); end
  def json(o); DualScreenExport.json(o); end
  def write(path, obj); DualScreenExport.write_file(path, json(obj)); end
  def now; (Time.now.to_f * 100).round / 100.0; end
  def in_cheat=(v); @in_cheat = v; end
  def in_cheat; @in_cheat; end

  # what differs per game: species ids, icons, shinies
  def sp_id(sp); OLD ? DualScreenExport.sid(sp) : sp.to_s; end

  def sp_name(sp)
    return DualScreenExport.species_name(sp) if OLD
    GameData::Species.get(sp).name rescue sp.to_s
  end

  def fusion?(sp); !OLD && sp.to_s =~ /\AB\d+H\d+\z/ ? true : false; end

  def icon(pkmn)
    x = DualScreenExport
    return (x.mon_icon(pkmn) rescue nil) if OLD
    return (x.pokemon_icon(pkmn) rescue nil) if x.respond_to?(:pokemon_icon)    # fusions have no icon file
    GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil
  end

  def shiny?(pkmn)
    ((OLD ? pkmn.isShiny? : pkmn.shiny?) ? true : false) rescue false
  end

  def pokemon?(obj); obj.is_a?(OLD ? PokeBattle_Pokemon : Pokemon); end

  # the app can't look up the name of a fusion
  def with_name(h, sp)
    h["spn"] = sp_name(sp) if fusion?(sp)
    h
  end

  def wild?(battle)
    return (battle.wildBattle? rescue false) if !OLD
    offline?(battle) && !battle.opponent
  end

  # Uranium: leave online battles and the Battle Tower alone
  def offline?(battle)
    return true if !OLD
    return false if !DualScreenExport::BATTLE_CLASSES.include?(battle.class.to_s)
    battle.internalbattle ? true : false
  rescue
    false
  end

  def data
    return @data if @data
    @data = (File.open(DATA_FILE, "rb") { |f| Marshal.load(f) } rescue nil) if File.exist?(DATA_FILE)
    @data = {} if !@data.is_a?(Hash)
    @data["hunt"] ||= {}
    h = @data["hunt"]
    h["enc"] ||= {}; h["total"] ||= 0; h["loads"] ||= 0; h["shinies"] ||= []
    @data["nuz"] ||= {}
    @data
  end

  def save_data
    Dir.mkdir(DIR) rescue nil
    tmp = DATA_FILE + ".tmp"
    File.open(tmp, "wb") { |f| f.write(Marshal.dump(data)) }
    File.delete(DATA_FILE) if File.exist?(DATA_FILE)
    File.rename(tmp, DATA_FILE)
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  def shiny_odds(species_list)
    nb = {}
    if (Settings::NUMBER_BATTLED_BOOSTS_SHINY_ODDS rescue false)
      species_list.each do |sp|
        t = ($Trainer.pokedex.number_battled_shiny_tier(sp.to_sym) rescue nil)
        nb[sp.to_s] = t if t && t[1].to_i > 0
      end
    end
    if OLD
      return {
        "chance" => SHINYPOKEMONCHANCE,
        "charm"  => ((hasConst?(PBItems, :SHINYCHARM) && $PokemonBag.pbQuantity(PBItems::SHINYCHARM) > 0) rescue false),
        "nb"     => nb
      }
    end
    {
      "chance" => (Settings::SHINY_POKEMON_CHANCE rescue 16),   # out of 65536
      "charm"  => ((GameData::Item.exists?(:SHINYCHARM) && $PokemonBag.pbHasItem?(:SHINYCHARM)) rescue false),
      "nb"     => nb    # number battled boost: [extra rolls, chance in 1000]
    }
  end

  def write_hunt
    h = data["hunt"]
    write(HUNT_FILE, {
      "t"       => now,
      "total"   => h["total"],
      "loads"   => h["loads"],
      "enc"     => h["enc"],
      "last"    => h["last"],
      "shinies" => h["shinies"],
      "odds"    => (shiny_odds(h["enc"].keys) rescue nil)
    })
    @hunt_sent = true
  end

  # fast-forward back to 1x when a shiny shows up
  def speed_to_normal
    c = defined?(DualScreenCheats) ? DualScreenCheats : nil
    if c && c.respond_to?(:set_speed) && c.respond_to?(:current_speed)     # not Fire Ash
      return false if c.current_speed.to_f <= 1
      c.set_speed(1)
      return true
    end
    return false if !$GameSpeed || $GameSpeed <= 1
    $GameSpeed = 1
    $frame = 0
    save_speed_setting(1) rescue nil
    true
  end

  # An area is a town map square, so a town with its buildings or a cave with all its
  # floors. Same as in the region guide.
  def save_key
    return DualScreenExport.bin($Trainer.name) + "-" + $Trainer.id.to_s if OLD
    ($Trainer.name.to_s + "-" + ($Trainer.id rescue $Trainer.public_ID rescue 0).to_s) rescue ""
  end

  def nuz_run
    return nil if !$Trainer
    r = data["nuz"][save_key]
    (r && r["on"]) ? r : nil
  end

  def town_map
    return pbLoadTownMapData if !OLD
    @town_map ||= load_data("Data/townmap.dat")
  end

  def area_of(map_id)
    return @area_cache[map_id] if @area_cache[map_id]
    if OLD
      pos = (pbGetMetadata(map_id, MetadataMapPosition) rescue nil)
    else
      md = (GameData::MapMetadata.try_get(map_id) rescue nil)
      pos = md ? md.town_map_position : nil
    end
    name = (pbGetMapNameFromId(map_id) rescue nil) || map_id.to_s
    a = if pos
      pt = ((town_map[pos[0]][2] || []).find { |p| p[0] == pos[1] && p[1] == pos[2] } rescue nil)
      pname = pt ? ((pbGetMessageFromHash(MessageTypes::PlaceNames, pt[2]) rescue nil) || pt[2]) : nil
      { "key" => "#{pos[0]},#{pos[1]},#{pos[2]}", "name" => (pname && !pname.to_s.empty?) ? pname.to_s : name, "region" => pos[0] }
    else
      { "key" => "m#{map_id}", "name" => name, "region" => -1 }
    end
    @area_cache[map_id] = a
  end

  def area_rec(r, map_id)
    a = area_of(map_id)
    r["areas"][a["key"]] ||= { "name" => a["name"], "region" => a["region"], "enc" => [] }
    [a["key"], r["areas"][a["key"]]]
  end

  def family(species)
    return sp_id((pbGetBabySpecies(species) rescue species)) if OLD
    d = GameData::Species.get(species)
    if fusion?(species)      # two families
      return "B#{family_number(d.body_pokemon)}H#{family_number(d.head_pokemon)}"
    end
    first_stage(d).species.to_s
  rescue
    species.to_s
  end

  # Infinite Fusion made get_previous_species and get_baby_species private
  def first_stage(d)
    return GameData::Species.get(d.get_baby_species) if d.respond_to?(:get_baby_species)
    6.times do
      pv = d.send(:get_previous_species)
      break if !pv || pv == d.species
      d = GameData::Species.get(pv)
    end
    d
  end

  def family_number(d); first_stage(d).id_number; end

  def mon_entry(pkmn, kind)
    with_name({
      "kind"  => kind,
      "sp"    => sp_id(pkmn.species),
      "fam"   => family(pkmn.species),
      "lv"    => (pkmn.level rescue 0),
      "shiny" => shiny?(pkmn),
      "icon"  => icon(pkmn),
      "map"   => ($game_map.map_id rescue 0),
      "t"     => now
    }, pkmn.species)
  end

  def register_mon(r, pkmn, area_key, kind)
    pid = (pkmn.personalID rescue nil)
    return if pid.nil?
    r["mons"][pid.to_s] ||= with_name({ "area" => area_key, "sp" => sp_id(pkmn.species), "name" => (pkmn.name rescue ""), "kind" => kind, "t" => now }, pkmn.species)
  end

  def record_death(pkmn, how)
    r = nuz_run
    return false if !r || !pkmn || (pkmn.egg? rescue false)
    pid = (pkmn.personalID rescue nil)
    return false if pid.nil? || r["dead"].any? { |d| d["pid"] == pid }
    m = r["mons"][pid.to_s] || {}
    r["dead"].push(with_name({
      "pid"  => pid, "name" => (pkmn.name rescue "?"), "sp" => sp_id(pkmn.species), "lv" => (pkmn.level rescue 0),
      "icon" => icon(pkmn),
      "area" => m["area"], "how" => how, "where" => ((pbGetMapNameFromId($game_map.map_id) rescue "") || ""), "t" => now
    }, pkmn.species))
    @nuz_dirty = true
    true
  end

  def write_nuz
    key = save_key
    r = data["nuz"][key]
    out = { "t" => now, "save" => key, "on" => !!(r && r["on"]) }
    if r
      out["start"] = r["start"]; out["areas"] = r["areas"]; out["dead"] = r["dead"]; out["mons"] = r["mons"]
    end
    write(NUZ_FILE, out)
    @nuz_key = key
    @nuz_dirty = false
  end

  def new_run
    { "on" => true, "start" => now, "areas" => {}, "dead" => [], "mons" => {} }
  end

  def battle_start(battle)
    @battle = nil
    return if !$Trainer || !wild?(battle)
    foes = (OLD ? battle.party2 : ((battle.pbParty(1) rescue nil) || battle.instance_variable_get(:@party2))) || []
    foes = foes.compact
    return if foes.empty?
    @battle = { :entries => {} }
    h = data["hunt"]
    r = nuz_run
    akey, area = r ? area_rec(r, $game_map.map_id) : nil
    shiny_found = false
    foes.each do |pk|
      sp = sp_id(pk.species)
      h["enc"][sp] = (h["enc"][sp] || 0) + 1
      h["total"] += 1
      shiny = shiny?(pk)
      h["last"] = { "sp" => sp, "shiny" => shiny, "t" => now }
      if shiny
        shiny_found = true
        h["shinies"].push({
          "sp" => sp, "name" => sp_name(pk.species), "lv" => (pk.level rescue 0),
          "icon" => icon(pk),
          "map" => ((pbGetMapNameFromId($game_map.map_id) rescue "") || ""),
          "enc" => h["enc"][sp], "total" => h["total"], "loads" => h["loads"], "t" => now
        })
        h["shinies"].shift while h["shinies"].length > MAX_SHINIES
      end
      if area && area["enc"].length < MAX_AREA_ENC
        e = mon_entry(pk, "wild")
        area["enc"].push(e)
        @battle[:entries][pk.object_id] = e
      end
      @battle[:area] = akey
    end
    if shiny_found
      h["last"]["slowed"] = speed_to_normal
    end
    save_data
    write_hunt
    write_nuz if r
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  def caught(list)
    r = nuz_run
    return if !r || !@battle
    (list || []).each do |pk|
      e = @battle[:entries][pk.object_id]
      if e
        e["res"] = "caught"
        e["pid"] = (pk.personalID rescue nil)
      end
      register_mon(r, pk, @battle[:area], "caught")
    end
    @nuz_dirty = true
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  def battle_end(battle, decision)
    b = @battle
    @battle = nil
    r = nuz_run
    return if !r
    if b
      # a bug contest catch doesn't come through pbStorePokemon
      b[:entries].each_value { |e| e["res"] ||= "caught" } if OLD && decision == 4 && b[:entries].length == 1
      b[:entries].each_value { |e| e["res"] ||= (RESULT[decision] == "caught" ? "ko" : (RESULT[decision] || "?")) }
    end
    check_party
    save_data
    write_nuz
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  def battler_fainted(battler)
    return if !nuz_run
    pk = battler.pokemon
    return if !pk || pk.hp > 0
    return if OLD ? !offline?(battler.battle) : (battler.opposes? rescue true)
    return if !(battler.battle.pbOwnedByPlayer?(battler.index) rescue true)
    record_death(pk, "battle")
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  # 0 HP = fainted, also outside battles
  def check_party
    return false if !nuz_run
    found = false
    ($Trainer.party || []).each { |pk| found = true if pk && !(pk.egg? rescue false) && pk.hp <= 0 && record_death(pk, "fainted") }
    found
  end

  # a gift counts as the area's catch if it's the first
  def gift_before
    ($Trainer.party || []).map { |pk| pk.object_id } rescue []
  end

  def gift_after(before, arg, ret)
    return if !ret || @in_cheat
    r = nuz_run
    return if !r
    pk = arg if pokemon?(arg)
    pk ||= ($Trainer.party || []).find { |p| !before.include?(p.object_id) }
    return if !pk || (pk.egg? rescue false)
    akey, area = area_rec(r, $game_map.map_id)
    e = mon_entry(pk, "gift")
    e["res"] = "gift"
    e["pid"] = (pk.personalID rescue nil)
    area["enc"].push(e) if area["enc"].length < MAX_AREA_ENC
    register_mon(r, pk, akey, "gift")
    save_data
    write_nuz
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  def game_loaded
    data["hunt"]["loads"] += 1
    save_data
    write_hunt
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  # commands from the app, nil = not ours
  #   {"op":"nuzlocke","on":true|false}   start or pause for this save
  #   {"op":"nuzlocke","reset":true}      start over
  def command(cmd)
    return nil if cmd["op"] != "nuzlocke"
    key = save_key
    r = data["nuz"][key]
    if cmd["reset"]
      data["nuz"][key] = new_run
      msg = "Nuzlocke run restarted"
    elsif cmd["on"]
      if r then r["on"] = true else data["nuz"][key] = new_run end
      msg = "Nuzlocke mode on"
    else
      r["on"] = false if r
      msg = "Nuzlocke mode off"
    end
    save_data
    write_nuz
    msg
  end

  def dex_sig
    if OLD
      t = (File.mtime("Data/dexdata.dat").to_i rescue 0)
      return "#{DEX_VERSION}-#{PBSpecies.maxValue}-#{PBMoves.maxValue}-#{t}"
    end
    n = (GameData::Species::DATA.size rescue 0)
    m = (GameData::Move::DATA.size rescue 0)
    t = (File.mtime("Data/species.dat").to_i rescue 0)
    "#{DEX_VERSION}-#{n}-#{m}-#{t}"
  end

  def dex_cached?(sig)
    return false if !File.exist?(DEX_FILE)
    head = File.open(DEX_FILE, "rb") { |f| f.read(160) } || ""
    head.include?("\"sig\":\"#{sig}\"")
  rescue
    false
  end

  def evo_kind(method)
    return "Map" if method == :Location
    pt = (GameData::Evolution.get(method).parameter rescue nil)
    [:Item, :Move, :Species, :Type].include?(pt) ? pt.to_s : nil
  end

  def dex_entry(sp, midx)
    h = {
      "s"  => STATS.map { |s| (sp.base_stats[s] rescue 0) || 0 },
      "a"  => (sp.abilities || []).map { |v| v.to_s },
      "h"  => (sp.hidden_abilities || []).map { |v| v.to_s },
      "e"  => (sp.get_evolutions(true) rescue []).map { |to, meth, param|
                k = evo_kind(meth)
                [to.to_s, meth.to_s, (param.is_a?(Symbol) ? param.to_s : param), k]
              },
      "l"  => (sp.moves || []).map { |lv, m| [lv, midx[m]] }.select { |x| x[1] },
      "t"  => (sp.tutor_moves || []).map { |m| midx[m] }.compact.uniq,
      "g"  => (sp.egg_moves || []).map { |m| midx[m] }.compact.uniq,
      "c"  => (sp.category rescue ""),
      "d"  => (sp.pokedex_entry rescue ""),
      "ht" => (sp.height rescue 0), "wt" => (sp.weight rescue 0),
      "cr" => (sp.catch_rate rescue 0),
      "gr" => (sp.growth_rate.to_s rescue ""),
      "gd" => (sp.gender_ratio.to_s rescue ""),
      "eg" => ((sp.egg_groups || []).map { |v| v.to_s } rescue [])
    }
    pv = (sp.send(:get_previous_species) rescue sp.species)
    h["p"] = pv.to_s if pv && pv != sp.species
    h
  end

  # Uranium. dexdata.dat has 76 bytes per species; learnsets, egg moves and evolutions are
  # [offset, length] tables at the start of their own files.
  def raw_file(name)
    DualScreenExport.bin(pbRgssOpen("Data/" + name, "rb") { |f| f.read })
  end

  def raw_part(raw, sp)
    first = raw[0, 4].unpack("V")[0].to_i / 8
    return [0, 0] if sp > first
    raw[(sp - 1) * 8, 8].unpack("VV")
  end

  def raw_words(raw, sp)
    off, len = raw_part(raw, sp)
    len > 0 ? raw[off, len * 2].unpack("v*") : []
  end

  # [[method, parameter, species], ...] and the species it evolves from
  def old_evos(raw, sp)
    off, len = raw_part(raw, sp)
    to = []; from = nil
    (len / 5).times do |i|
      kind, par, other = raw[off + i * 5, 5].unpack("Cvv")
      next if other <= 0 || other > PBSpecies.maxValue
      case kind & 0xC0
      when 0x00 then to.push([kind & 0x3F, par, other])
      when 0x40 then from ||= other
      end
    end
    [to, from]
  end

  def old_evo(evo)
    x = DualScreenExport
    meth = PBEvolution::EVONAMES[evo[0]] || evo[0].to_s
    par = evo[1]; kind = nil
    case PBEvolution::EVOPARAM[evo[0]]
    when 0, nil then par = nil
    when 2 then par = x.iid(par); kind = "Item"
    when 3 then par = x.mid(par); kind = "Move"
    when 4 then par = x.sid(par); kind = "Species"
    when 5 then par = x.type_name(par); kind = "Type"
    end
    kind = "Map" if meth == "Location"
    [x.sid(evo[2]), meth, par, kind]
  end

  def old_gender(v)
    case v
    when 0 then "AlwaysMale"
    when 254 then "AlwaysFemale"
    when 255 then "Genderless"
    else { 31 => "FemaleOneEighth", 63 => "Female25Percent", 127 => "Female50Percent",
           191 => "Female75Percent", 223 => "FemaleSevenEighths" }[v] || ""
    end
  end

  def old_raw
    tms = {}
    (load_data("Data/tm.dat") || []).each_with_index do |list, mv|
      (list || []).each { |sp| (tms[sp] ||= []).push(mv) }
    end
    { :dex => raw_file("dexdata.dat"), :atk => raw_file("attacksRS.dat"),
      :egg => raw_file("eggEmerald.dat"), :evo => raw_file("evolutions.dat"), :tms => tms }
  end

  def old_entry(sp, midx, raw)
    abil = DualScreenExport.const_map(PBAbilities)
    b = raw[:dex][76 * (sp - 1), 76]
    c = b.unpack("C*")
    to, from = old_evos(raw[:evo], sp)
    learn = []
    raw_words(raw[:atk], sp).each_slice(2) { |lv, mv| learn.push([lv, midx[mv]]) if midx[mv] }
    h = {
      "s"  => [c[10], c[11], c[12], c[14], c[15], c[13]],      # speed comes 4th in the file
      "a"  => [c[29], c[30]].map { |a| abil[a] }.compact.uniq,
      "h"  => c[40, 4].map { |a| abil[a] }.compact.uniq,
      "e"  => to.map { |e| old_evo(e) },
      "l"  => learn,
      "t"  => (raw[:tms][sp] || []).map { |mv| midx[mv] }.compact.uniq,
      "g"  => raw_words(raw[:egg], sp).map { |mv| midx[mv] }.compact.uniq,
      "c"  => (pbGetMessage(MessageTypes::Kinds, sp) rescue ""),
      "d"  => (pbGetMessage(MessageTypes::Entries, sp) rescue ""),
      "ht" => b[33, 2].unpack("v")[0], "wt" => b[35, 2].unpack("v")[0],
      "cr" => c[16],
      "gr" => GROWTH[c[20]] || "",
      "gd" => old_gender(c[18]),
      "eg" => []
    }
    h["p"] = DualScreenExport.sid(from) if from && from != sp
    h
  end

  # [move ids, species] for the build
  def dex_lists
    moves = []; list = []
    if OLD
      x = DualScreenExport
      (1..PBMoves.maxValue).each { |i| moves.push(i) if x.const_map(PBMoves)[i] }
      (1..PBSpecies.maxValue).each { |i| list.push(i) if x.const_map(PBSpecies)[i] }
      return [moves, list]
    end
    GameData::Move.each { |m| moves.push(m.id) }
    nb = DualScreenExport.respond_to?(:nb_pokemon) ? DualScreenExport.nb_pokemon : nil
    GameData::Species.each do |s|
      next if nb && (s.id_number < 1 || s.id_number > nb)     # Infinite Fusion: no fusions
      list.push(s)
    end
    [moves, list]
  end

  # {move index => "TM01"}
  def dex_tms(midx)
    tms = {}
    if OLD
      (1..PBItems.maxValue).each do |it|
        d = $ItemData[it]
        next if !d || (d[ITEMUSE] != 3 && d[ITEMUSE] != 4)
        i = midx[d[ITEMMACHINE]]
        tms[i.to_s] = DualScreenExport.item_name(it) if i && !tms[i.to_s]
      end
      return tms
    end
    GameData::Item.each do |it|
      next if !(it.is_machine? rescue false) || !it.move
      i = midx[it.move]
      tms[i.to_s] = it.name if i && !tms[i.to_s]
    end
    tms
  end

  def dex_abilities
    abil = {}
    if OLD
      DualScreenExport.const_map(PBAbilities).each do |i, id|
        next if i <= 0
        abil[id] = [PBAbilities.getName(i), (pbGetMessage(MessageTypes::AbilityDescs, i) rescue "")]
      end
      return abil
    end
    GameData::Ability.each { |a| abil[a.id.to_s] = [a.name, (a.description rescue "")] }
    abil
  end

  # a few species per call, true when it's done
  def dex_step
    if !@dex
      sig = dex_sig
      if dex_cached?(sig)
        @dex_done = true
        return true
      end
      moves, list = dex_lists
      midx = {}
      moves.each_with_index { |m, i| midx[m] = i }
      @dex = { :sig => sig, :moves => moves, :midx => midx, :list => list, :i => 0, :parts => [],
               :raw => (OLD ? old_raw : nil) }
    end
    d = @dex
    d[:list][d[:i], DEX_PER_STEP].each do |sp|
      entry = ((OLD ? old_entry(sp, d[:midx], d[:raw]) : dex_entry(sp, d[:midx])) rescue { "s" => [] })
      d[:parts].push(DualScreenExport.json_str(OLD ? sp_id(sp) : sp.id.to_s) + ":" + json(entry))
    end
    d[:i] += DEX_PER_STEP
    return false if d[:i] < d[:list].length
    moves = d[:moves].map { |m| OLD ? DualScreenExport.mid(m) : m.to_s }
    text = "{\"sig\":" + DualScreenExport.json_str(d[:sig]) + ",\"version\":#{DEX_VERSION},\"generated\":#{Time.now.to_i}" +
           ",\"moves\":" + json(moves) + ",\"tms\":" + json(dex_tms(d[:midx])) + ",\"abilities\":" + json(dex_abilities) +
           ",\"species\":{" + d[:parts].join(",") + "}}"
    DualScreenExport.write_file(DEX_FILE, text)
    @dex = nil
    @dex_done = true
    true
  end

  def update
    return if !$Trainer || !$game_map
    @frame += 1
    if !@dex_done
      dex_step if DualScreenExport.idle?
      return
    end
    return if @frame % 30 != 0 || !DualScreenExport.idle?
    write_hunt if !@hunt_sent
    if save_key != @nuz_key
      write_nuz
    elsif nuz_run && (check_party | @nuz_dirty)
      save_data
      write_nuz
    end
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
    @dex_done = true if @dex   # don't retry a failing build every frame
    @dex = nil
  end
end

class Scene_Map
  alias __dstrack_update update unless method_defined?(:__dstrack_update)
  def update
    __dstrack_update
    DualScreenTrack.update
  end
end

# count and check for shinies at the start, look at the result at the end
DualScreenHooks.register("PokeBattle_Battle", :pbStartBattle) do |battle, orig, args, blk|
  DualScreenTrack.battle_start(battle)
  ret = battle.send(orig, *args, &blk)
  DualScreenTrack.battle_end(battle, ret)
  ret
end

DualScreenHooks.register("PokeBattle_Battle", :pbRecordAndStoreCaughtPokemon) do |battle, orig, args, blk|
  DualScreenTrack.caught((battle.instance_variable_get(:@caughtPokemon) || []).dup) rescue nil
  battle.send(orig, *args, &blk)
end

# Uranium stores the catch right away. pbStorePokemon asks for the nickname first.
if DualScreenTrack::OLD
  DualScreenHooks.register("PokeBattle_Battle", :pbStorePokemon) do |battle, orig, args, blk|
    ret = battle.send(orig, *args, &blk)
    DualScreenTrack.caught([args[0]]) if DualScreenTrack.offline?(battle)
    ret
  end
end

DualScreenHooks.register("PokeBattle_Battler", :pbFaint) do |battler, orig, args, blk|
  ret = battler.send(orig, *args, &blk)
  DualScreenTrack.battler_fainted(battler)
  ret
end

# pbAddPokemonID is Infinite Fusion's own. A string, because blocks can't pass blocks on in 1.8.
["pbAddPokemon", "pbAddPokemonSilent", "pbAddToParty", "pbAddToPartySilent", "pbAddForeignPokemon", "pbAddPokemonID"].each do |m|
  begin
    next if !Object.private_method_defined?(m) && !Object.method_defined?(m)
    orig = "__dstrack_#{m}"
    # Uranium calls some of these as Kernel.pbXxx: that only works while they stay public
    vis = Object.private_method_defined?(m) ? "private" : "public"
    next if Object.private_method_defined?(orig) || Object.method_defined?(orig)
    Object.class_eval("alias #{orig} #{m}\n" +
      "def #{m}(*args, &blk)\n" +
      "  before = DualScreenTrack.gift_before\n" +
      "  ret = #{orig}(*args, &blk)\n" +
      "  DualScreenTrack.gift_after(before, args[0], ret)\n" +
      "  ret\n" +
      "end\n" +
      "#{vis} :#{m}")
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end
end

# Every loaded save counts as a soft reset. Uranium has no Game.load, but "Continue" is the
# only one that calls pbAutoplayOnSave.
if DualScreenTrack::OLD
  class Object
    if (private_method_defined?(:pbAutoplayOnSave) || method_defined?(:pbAutoplayOnSave)) &&
       !private_method_defined?(:__dstrack_autoplay) && !method_defined?(:__dstrack_autoplay)
      was_private = private_method_defined?(:pbAutoplayOnSave)
      alias __dstrack_autoplay pbAutoplayOnSave
      def pbAutoplayOnSave(*args)
        DualScreenTrack.game_loaded
        __dstrack_autoplay(*args)
      end
      private :pbAutoplayOnSave, :__dstrack_autoplay if was_private
    end
  end
else
  module Game
    class << self
      if method_defined?(:load) && !method_defined?(:__dstrack_load)
        alias __dstrack_load load
        def load(*args, &blk)
          ret = __dstrack_load(*args, &blk)
          DualScreenTrack.game_loaded
          ret
        end
      end
    end
  end
end

# also: Pokemon from cheats aren't Nuzlocke gifts
if defined?(DualScreenCheats)
  module DualScreenCheats
    class << self
      if method_defined?(:run) && !method_defined?(:__dstrack_run)
        alias __dstrack_run run
        def run(cmd)
          r = DualScreenTrack.command(cmd)
          return r if r
          was = DualScreenTrack.in_cheat   # nested: a PC command inside pc_open
          begin
            DualScreenTrack.in_cheat = true
            __dstrack_run(cmd)
          ensure
            DualScreenTrack.in_cheat = was
          end
        end
      end
    end
  end
end
