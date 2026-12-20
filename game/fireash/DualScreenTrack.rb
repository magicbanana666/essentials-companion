#===============================================================================
# Dual Screen Track (Essentials Companion): Pokédex data, Nuzlocke tracker and
# shiny hunt counter. Load after DualScreenExport and DualScreenCheats.
#
#   DualScreen/dex.json       species details for the Pokédex tab: base stats,
#                             abilities, evolutions, learnsets, TM list. Built a
#                             few species per frame once, then cached (sig).
#   DualScreen/hunt.json      wild encounters per species, game loads (= soft
#                             resets), shiny log and the shiny odds.
#   DualScreen/nuzlocke.json  the Nuzlocke run of the loaded save: encounters
#                             and gifts per area, Pokémon obtained, deaths.
#   DualScreen/track.dat      the tracker's own memory (Marshal). The save file
#                             is never touched.
# Everything is wrapped in rescue: a failure here never stops the game.
#===============================================================================
module DualScreenTrack
  DIR          = DualScreenExport::DIR
  DEX_FILE     = DIR + "/dex.json"
  HUNT_FILE    = DIR + "/hunt.json"
  NUZ_FILE     = DIR + "/nuzlocke.json"
  DATA_FILE    = DIR + "/track.dat"
  DEX_VERSION  = 1
  DEX_PER_STEP = 40          # species per frame while building dex.json
  MAX_AREA_ENC = 12          # encounters kept per area (enough for the dupes clause)
  MAX_SHINIES  = 60
  STATS = [:HP, :ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED]
  RESULT = { 1 => "ko", 2 => "lost", 3 => "ran", 4 => "caught", 5 => "draw" }

  @data       = nil   # { "hunt" => {...}, "nuz" => { save key => run } }
  @dex        = nil   # build state of dex.json
  @dex_done   = false
  @battle     = nil   # the running wild battle: { entries: {object_id => entry} }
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
  def now; Time.now.to_f.round(2); end
  def in_cheat=(v); @in_cheat = v; end
  def in_cheat; @in_cheat; end

  #-----------------------------------------------------------------------------
  # Own memory (track.dat)
  #-----------------------------------------------------------------------------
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

  #-----------------------------------------------------------------------------
  # Shiny hunt
  #-----------------------------------------------------------------------------
  def shiny_odds(species_list)
    nb = {}
    if (Settings::NUMBER_BATTLED_BOOSTS_SHINY_ODDS rescue false)
      species_list.each do |sp|
        t = ($Trainer.pokedex.number_battled_shiny_tier(sp.to_sym) rescue nil)
        nb[sp.to_s] = t if t && t[1].to_i > 0
      end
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

  # Fire Ash's fast-forward (BetterFastForward): back to 1x when a shiny shows up
  def speed_to_normal
    return false if !$GameSpeed || $GameSpeed <= 1
    $GameSpeed = 1
    $frame = 0
    save_speed_setting(1) rescue nil
    true
  end

  #-----------------------------------------------------------------------------
  # Nuzlocke: areas are town map squares (a town with its buildings, a route,
  # a cave with all its floors), like the region guide.
  #-----------------------------------------------------------------------------
  def save_key
    ($Trainer.name.to_s + "-" + ($Trainer.id rescue $Trainer.public_ID rescue 0).to_s) rescue ""
  end

  def nuz_run
    return nil if !$Trainer
    r = data["nuz"][save_key]
    (r && r["on"]) ? r : nil
  end

  def area_of(map_id)
    return @area_cache[map_id] if @area_cache[map_id]
    md = (GameData::MapMetadata.try_get(map_id) rescue nil)
    pos = md ? md.town_map_position : nil
    name = (pbGetMapNameFromId(map_id) rescue nil) || map_id.to_s
    a = if pos
      pt = ((pbLoadTownMapData[pos[0]][2] || []).find { |p| p[0] == pos[1] && p[1] == pos[2] } rescue nil)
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
    (GameData::Species.get(species).get_baby_species rescue species).to_s
  end

  def mon_entry(pkmn, kind)
    {
      "kind"  => kind,
      "sp"    => pkmn.species.to_s,
      "fam"   => family(pkmn.species),
      "lv"    => (pkmn.level rescue 0),
      "shiny" => (pkmn.shiny? rescue false),
      "icon"  => (GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil),
      "map"   => ($game_map.map_id rescue 0),
      "t"     => now
    }
  end

  def register_mon(r, pkmn, area_key, kind)
    pid = (pkmn.personalID rescue nil)
    return if pid.nil?
    r["mons"][pid.to_s] ||= { "area" => area_key, "sp" => pkmn.species.to_s, "name" => (pkmn.name rescue ""), "kind" => kind, "t" => now }
  end

  def record_death(pkmn, how)
    r = nuz_run
    return false if !r || !pkmn || (pkmn.egg? rescue false)
    pid = (pkmn.personalID rescue nil)
    return false if pid.nil? || r["dead"].any? { |d| d["pid"] == pid }
    m = r["mons"][pid.to_s] || {}
    r["dead"].push({
      "pid"  => pid, "name" => (pkmn.name rescue "?"), "sp" => pkmn.species.to_s, "lv" => (pkmn.level rescue 0),
      "icon" => (GameData::Species.icon_filename_from_pokemon(pkmn) rescue nil),
      "area" => m["area"], "how" => how, "where" => ((pbGetMapNameFromId($game_map.map_id) rescue "") || ""), "t" => now
    })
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

  #-----------------------------------------------------------------------------
  # Events
  #-----------------------------------------------------------------------------
  def battle_start(battle)
    @battle = nil
    return if !$Trainer || !(battle.wildBattle? rescue false)
    foes = ((battle.pbParty(1) rescue nil) || battle.instance_variable_get(:@party2) || []).compact
    return if foes.empty?
    @battle = { entries: {} }
    h = data["hunt"]
    r = nuz_run
    akey, area = r ? area_rec(r, $game_map.map_id) : nil
    shiny_found = false
    foes.each do |pk|
      sp = pk.species.to_s
      h["enc"][sp] = (h["enc"][sp] || 0) + 1
      h["total"] += 1
      shiny = (pk.shiny? rescue false)
      h["last"] = { "sp" => sp, "shiny" => shiny, "t" => now }
      if shiny
        shiny_found = true
        h["shinies"].push({
          "sp" => sp, "name" => (GameData::Species.get(pk.species).name rescue sp), "lv" => (pk.level rescue 0),
          "icon" => (GameData::Species.icon_filename_from_pokemon(pk) rescue nil),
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
    return if !pk || (battler.opposes? rescue true) || pk.hp > 0
    return if !(battler.battle.pbOwnedByPlayer?(battler.index) rescue true)
    record_death(pk, "battle")
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log_error(e)
  end

  # Party HP check: a Pokémon at 0 HP has fainted (also outside battles)
  def check_party
    return false if !nuz_run
    found = false
    ($Trainer.party || []).each { |pk| found = true if pk && !(pk.egg? rescue false) && pk.hp <= 0 && record_death(pk, "fainted") }
    found
  end

  # Gift Pokémon (pbAddPokemon & co.): the area's catch if it is the first
  def gift_before
    ($Trainer.party || []).map(&:object_id) rescue []
  end

  def gift_after(before, arg, ret)
    return if !ret || @in_cheat
    r = nuz_run
    return if !r
    pk = arg if arg.is_a?(Pokemon)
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

  # Commands from the app (cmd.json, see DualScreenCheats.run). nil = not ours.
  #   {"op":"nuzlocke","on":true|false}   start / pause tracking for this save
  #   {"op":"nuzlocke","reset":true}      forget this save's run, start anew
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

  #-----------------------------------------------------------------------------
  # dex.json
  #-----------------------------------------------------------------------------
  def dex_sig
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
    mi = proc { |m| midx[m] }
    h = {
      "s"  => STATS.map { |s| (sp.base_stats[s] rescue 0) || 0 },
      "a"  => (sp.abilities || []).map(&:to_s),
      "h"  => (sp.hidden_abilities || []).map(&:to_s),
      "e"  => (sp.get_evolutions(true) rescue []).map { |to, meth, param|
                k = evo_kind(meth)
                [to.to_s, meth.to_s, (param.is_a?(Symbol) ? param.to_s : param), k]
              },
      "l"  => (sp.moves || []).map { |lv, m| [lv, mi.call(m)] }.select { |x| x[1] },
      "t"  => (sp.tutor_moves || []).map(&mi).compact.uniq,
      "g"  => (sp.egg_moves || []).map(&mi).compact.uniq,
      "c"  => (sp.category rescue ""),
      "d"  => (sp.pokedex_entry rescue ""),
      "ht" => (sp.height rescue 0), "wt" => (sp.weight rescue 0),
      "cr" => (sp.catch_rate rescue 0),
      "gr" => (sp.growth_rate.to_s rescue ""),
      "gd" => (sp.gender_ratio.to_s rescue ""),
      "eg" => ((sp.egg_groups || []).map(&:to_s) rescue [])
    }
    pv = (sp.get_previous_species rescue sp.species)
    h["p"] = pv.to_s if pv && pv != sp.species
    h
  end

  # A few species per call; writes dex.json at the end. Returns true when done.
  def dex_step
    if !@dex
      sig = dex_sig
      if dex_cached?(sig)
        @dex_done = true
        return true
      end
      moves = []
      GameData::Move.each { |m| moves.push(m.id) }
      midx = {}
      moves.each_with_index { |m, i| midx[m] = i }
      list = []
      GameData::Species.each { |s| list.push(s) }
      @dex = { sig: sig, moves: moves, midx: midx, list: list, i: 0, parts: [] }
    end
    d = @dex
    d[:list][d[:i], DEX_PER_STEP].each do |sp|
      entry = (dex_entry(sp, d[:midx]) rescue { "s" => [] })
      d[:parts].push(DualScreenExport.json_str(sp.id.to_s) + ":" + json(entry))
    end
    d[:i] += DEX_PER_STEP
    return false if d[:i] < d[:list].length
    tms = {}
    GameData::Item.each do |it|
      next if !(it.is_machine? rescue false) || !it.move
      i = d[:midx][it.move]
      tms[i.to_s] = it.name if i && !tms[i.to_s]
    end
    abil = {}
    GameData::Ability.each { |a| abil[a.id.to_s] = [a.name, (a.description rescue "")] }
    text = "{\"sig\":" + DualScreenExport.json_str(d[:sig]) + ",\"version\":#{DEX_VERSION},\"generated\":#{Time.now.to_i}" +
           ",\"moves\":" + json(d[:moves].map(&:to_s)) + ",\"tms\":" + json(tms) + ",\"abilities\":" + json(abil) +
           ",\"species\":{" + d[:parts].join(",") + "}}"
    DualScreenExport.write_file(DEX_FILE, text)
    @dex = nil
    @dex_done = true
    true
  end

  #-----------------------------------------------------------------------------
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

#===============================================================================
# Hooks
#===============================================================================
class Scene_Map
  alias __dstrack_update update unless method_defined?(:__dstrack_update)
  def update
    __dstrack_update
    DualScreenTrack.update
  end
end

# Wild battles: count encounters / check for shinies at the start, results at the end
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

DualScreenHooks.register("PokeBattle_Battler", :pbFaint) do |battler, orig, args, blk|
  ret = battler.send(orig, *args, &blk)
  DualScreenTrack.battler_fainted(battler)
  ret
end

# Gift Pokémon
[:pbAddPokemon, :pbAddPokemonSilent, :pbAddToParty, :pbAddToPartySilent, :pbAddForeignPokemon].each do |m|
  begin
    next if !Object.private_method_defined?(m) && !Object.method_defined?(m)
    orig = :"__dstrack_#{m}"
    next if Object.private_method_defined?(orig) || Object.method_defined?(orig)
    Object.send(:alias_method, orig, m)
    Object.send(:define_method, m) do |*args, &blk|
      before = DualScreenTrack.gift_before
      ret = send(orig, *args, &blk)
      DualScreenTrack.gift_after(before, args[0], ret)
      ret
    end
    Object.send(:private, m)
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end
end

# Every loaded save counts as a soft reset for the hunt counter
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

# Our commands; Pokémon added by cheats are not Nuzlocke gifts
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
