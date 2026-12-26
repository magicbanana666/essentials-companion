# Everything for the Battle tab: foe details, field, trainer's team, catch chances,
# damage both ways, who goes first. Runs once per round.
# Damage comes from the game's own pbCalcDamage, with a fixed roll, no crits and a
# scene that does nothing. Everything it touches is put back afterwards. What fails
# is left out.
#
# Same file for Fire Ash and Infinite Fusion. Fire Ash loads it after DualScreenExport,
# Infinite Fusion (alphabetical) before DualScreenCompanion: see register_hooks.
module DualScreenBattle
  STAT_KEYS  = [:HP, :ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED]
  STAGE_KEYS = [:ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED, :ACCURACY, :EVASION]
  # classes whose pbCalcDamage doesn't change anything
  SAFE_CALC  = ["PokeBattle_Move", "PokeBattle_FixedDamageMove"]
  ULTRA_BEASTS = [:NIHILEGO, :BUZZWOLE, :PHEROMOSA, :XURKITREE, :CELESTEELA,
                  :KARTANA, :GUZZLORD, :POIPOLE, :NAGANADEL, :STAKATAKA, :BLACEPHALON]
  # abilities that block a move type. The game checks this in
  # pbSuccessCheckAgainstTarget, but that one has side effects.
  IMMUNE_ABILITIES = {
    :ELECTRIC => [:VOLTABSORB, :LIGHTNINGROD, :MOTORDRIVE],
    :WATER    => [:WATERABSORB, :STORMDRAIN, :DRYSKIN],
    :FIRE     => [:FLASHFIRE],
    :GRASS    => [:SAPSIPPER]
  }
  SIDE_EFFECTS = [:Reflect, :LightScreen, :AuroraVeil, :Tailwind, :Spikes, :ToxicSpikes, :StealthRock, :StickyWeb]

  # swallows messages and animations
  class NullScene
    def method_missing(*_args); nil; end
    def respond_to_missing?(*_args); true; end
  end

  # not a constant: the companion plugin may load after this file
  def self.fusion_game?
    (DualScreenExport::GAME_ID rescue "fireash") == "infinitefusion"
  end

  @roll = nil   # nil normally; :min / :max while computing damage
  @logged = 0

  def self.roll; @roll; end

  # without our pbRandom and pbIsCritical? hooks this would use up the battle's own
  # random numbers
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
      h = { "name"    => (pk.name rescue "?"),
            "level"   => (pk.level rescue 0),
            "icon"    => (GameData::Species.icon_filename_from_pokemon(pk) rescue nil),
            "fainted" => (pk.fainted? rescue false),
            "active"  => active.any? { |a| a.equal?(pk) } }
      if fusion_game?
        h["icon"] = (DualScreenExport.pokemon_icon(pk) rescue nil)
        f = DualScreenExport.pokemon_fusion(pk)
        h["fusion"] = f if f
      end
      h
    end.compact
    { "names" => names, "team" => team }
  end

  # Same formula as pbCaptureCalc in v19.1, critical captures included.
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
    # IF has battles where every ball bounces off
    return 0.0 if fusion_game? && $game_switches && $game_switches[SWITCH_CANNOT_CATCH_POKEMON]
    return 100.0 if defined?(DualScreenCheats) && (DualScreenCheats.catch_all rescue false)
    pkmn = b.pokemon
    rate = pkmn.species_data.catch_rate
    ub = ULTRA_BEASTS.include?(pkmn.species)
    if !ub || ball == :BEASTBALL
      rate = BallHandlers.modifyCatchRate(ball, rate, battle, b, ub)
    else
      rate /= 10
    end
    rate = [rate * 1.5, 255].min if fusion_game? && (battle.caughtOffGuard rescue false)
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
    # IF: the last ball of its kind has a bonus, and always works on a shiny
    if fusion_game? && $PokemonBag.pbQuantity(ball) == 1
      return 100.0 if pkmn.shiny?
      q = [(x * 6 / 12) / 256.0, 1.0].min
      return ((q + (1 - q) * p**4) * 1000).round / 10.0
    end
    if !fusion_game? && (Settings::ENABLE_CRITICAL_CAPTURES rescue false)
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

  # run the game's own damage code without changing the battle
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

  # for the 0.75x of spread moves
  def self.num_targets(battle, user, move, foes)
    t = move.pbTarget(user)
    return 1 if t.num_targets <= 1
    n = foes.size
    n += (battle.battlers || []).compact.count { |b| !b.fainted? && !b.equal?(user) && !b.opposes?(user.index) } if t.id.to_s.include?("Others") || t.id.to_s.include?("AllBattlers")
    [n, 1].max
  end

  # {"min", "max", "hits" => [lo, hi], "immune"}, nil if unknown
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

  # a foe's move, also against the rest of your party (for switching)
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

  # fixed roll and no crits, only while we calculate damage
  def self.register_hooks
    return if @registered
    @registered = true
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
  end
end

DualScreenBattle.register_hooks if defined?(DualScreenHooks)
