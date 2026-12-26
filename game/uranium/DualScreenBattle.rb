# Everything for the Battle tab: foe details, field, trainer's team, catch chances,
# damage both ways, who goes first. Runs once per round.
#
# Uranium's own pbCalcDamage uses up gems and berries, changes types and shows messages, and
# pbPriority uses the battle's random numbers. So neither is called here: the damage formula
# is written out again below, bugs of the game included, and only reads the battle.
# tools/test_uranium_real.rb compares it with the game's own one.
#
# Loads after DualScreenCompanion.rb. Same rules as that file (Ruby 1.8, ASCII).
module DualScreenBattle
  X = DualScreenExport
  # app order [HP, Atk, Def, SpAtk, SpDef, Speed] => index in Uranium's arrays
  UI2V = [0, 1, 2, 4, 5, 3]
  STAGE_KEYS = [["ATTACK", :ATTACK], ["DEFENSE", :DEFENSE], ["SPECIAL_ATTACK", :SPATK], ["SPECIAL_DEFENSE", :SPDEF],
                ["SPEED", :SPEED], ["ACCURACY", :ACCURACY], ["EVASION", :EVASION]]
  SIDE_EFFECTS = [:Reflect, :LightScreen, :Tailwind, :Spikes, :ToxicSpikes, :StealthRock, :StickyWeb,
                  :Safeguard, :Mist, :LuckyChant]
  WEATHERS = { 1 => "Sun", 2 => "Rain", 3 => "Sandstorm", 4 => "Hail", 5 => "Shadow sky", 6 => "Strong winds",
               7 => "Heavy rain", 8 => "Harsh sun", 9 => "Thunderstorm", 10 => "Fallout" }
  TERRAINS = [[:ElectricTerrain, "Electric"], [:GrassyTerrain, "Grassy"],
              [:MistyTerrain, "Misty"], [:StickyTerrain, "Sticky"]]

  # power or type depends on what happens during the turn: Present, Magnitude, Natural Gift,
  # Beat Up, Tri Attack. Endeavor, Psywave, OHKO and the counter moves have no fixed answer.
  UNKNOWN = [0x94, 0x95, 0x96, 0xC1, 0x164, 0x6E, 0x6F, 0x70, 0x71, 0x72, 0x73, 0xD4]
  NO_REFLECT = [0x10A, 0x16C]        # Brick Break, Glacial Spear

  STAGE_MUL = [2, 2, 2, 2, 2, 2, 2, 3, 4, 5, 6, 7, 8]
  STAGE_DIV = [8, 7, 6, 5, 4, 3, 2, 2, 2, 2, 2, 2, 2]
  LAUNCHER  = [93, 25, 56, 548, 621]
  JAW       = [24, 28, 75, 142, 248, 435]
  ACCEL     = [278, 306, 310, 550, 568]
  SOUND     = [3, 30, 161, 272, 275, 286, 297, 305, 312, 613, 617]
  RECKLESS  = [0xFA, 0xFB, 0xFC, 0xFD, 0xFE, 0x10B, 0x130]
  ITEM_12 = {
    :NORMAL => [:SILKSCARF], :FIGHTING => [:BLACKBELT], :FLYING => [:SHARPBEAK], :POISON => [:POISONBARB],
    :GROUND => [:SOFTSAND], :ROCK => [:HARDSTONE], :BUG => [:SILVERPOWDER], :GHOST => [:SPELLTAG],
    :STEEL => [:METALCOAT], :FIRE => [:CHARCOAL], :WATER => [:MYSTICWATER], :GRASS => [:MIRACLESEED],
    :ELECTRIC => [:MAGNET], :PSYCHIC => [:TWISTEDSPOON], :ICE => [:NEVERMELTICE], :DRAGON => [:DRAGONFANG],
    :DARK => [:BLACKGLASSES] }
  PLATES = {
    :FIGHTING => :FISTPLATE, :FLYING => :SKYPLATE, :POISON => :TOXICPLATE, :GROUND => :EARTHPLATE,
    :ROCK => :STONEPLATE, :BUG => :INSECTPLATE, :GHOST => :SPOOKYPLATE, :STEEL => :IRONPLATE, :FIRE => :FLAMEPLATE,
    :WATER => :SPLASHPLATE, :GRASS => :MEADOWPLATE, :ELECTRIC => :ZAPPLATE, :PSYCHIC => :MINDPLATE,
    :ICE => :ICICLEPLATE, :DRAGON => :DRACOPLATE, :DARK => :DREADPLATE, :FAIRY => :PIXIEPLATE }
  INCENSE = { :ROCK => [:ROCKINCENSE], :GRASS => [:ROSEINCENSE], :WATER => [:SEAINCENSE, :WAVEINCENSE], :PSYCHIC => [:ODDINCENSE] }
  LEGEND_ORBS = [[:PALKIA, :LUSTROUSORB, [:DRAGON, :WATER]], [:DIALGA, :ADAMANTORB, [:DRAGON, :STEEL]],
                 [:GIRATINA, :GRISEOUSORB, [:DRAGON, :GHOST]]]
  BERRIES = {
    :FIGHTING => :CHOPLEBERRY, :FLYING => :COBABERRY, :POISON => :KEBIABERRY, :GROUND => :SHUCABERRY,
    :ROCK => :CHARTIBERRY, :BUG => :TANGABERRY, :GHOST => :KASIBBERRY, :STEEL => :BABIRIBERRY, :FIRE => :OCCABERRY,
    :WATER => :PASSHOBERRY, :GRASS => :RINDOBERRY, :ELECTRIC => :WACANBERRY, :PSYCHIC => :PAYAPABERRY,
    :ICE => :YACHEBERRY, :DRAGON => :HABANBERRY, :DARK => :COLBURBERRY, :FAIRY => :ROSELIBERRY, :NUCLEAR => :HAFLIBERRY }
  # abilities that stop a type completely
  IMMUNE = {
    :GRASS => [:SAPSIPPER], :WATER => [:STORMDRAIN], :ELECTRIC => [:LIGHTNINGROD, :MOTORDRIVE],
    :FIRE => [:FLASHFIRE], :NUCLEAR => [:LEADSKIN], :FAIRY => [:DISENCHANT] }
  # these also heal, and don't work under Heal Block
  ABSORB = { :WATER => [:DRYSKIN, :WATERABSORB], :ELECTRIC => [:VOLTABSORB] }
  MINIMIZE = [:BODYSLAM, :DRAGONRUSH, :FLYINGPRESS, :PHANTOMFORCE, :SHADOWFORCE, :STEAMROLLER, :STOMP]

  @logged = 0

  def self.safe(log = true)
    yield
  rescue Exception => e
    raise e if X.fatal?(e)
    if log && @logged < 5
      @logged += 1
      X.log_error(e)
    end
    nil
  end

  def self.type_sym(t); (X.const_map(PBTypes)[t] || "").to_sym rescue nil; end
  def self.mul(v, f); (v * f).round; end
  def self.fx(b, name); b.effects[PBEffects.const_get(name)]; end
  def self.field(battle, name); battle.field.effects[PBEffects.const_get(name)]; end

  # adds to the entries made by DualScreenExport.battle_info
  def self.enrich(battle, ret)
    by_idx = {}
    (battle.battlers || []).each { |b| by_idx[b.index] = b if b && b.pokemon && !b.isFainted? }
    foes = by_idx.values.select { |b| battle.pbIsOpposing?(b.index) }
    mine = by_idx.values - foes
    ret["v"] = 2
    ret["field"] = safe { field_info(battle) }
    ret["foes"].each do |f|
      b = by_idx[f["index"]]
      next if !b
      info = safe { mon_extra(b, true) }
      f.update(info) if info
      f["catch"] = safe { catch_chances(battle, b) } if ret["wild"]
      f["moves"] = safe { X.real_moves(b.moves).map { |m| move_entry(battle, b, m, mine) } }
    end
    ret["mine"].each do |m|
      b = by_idx[m["index"]]
      next if !b
      info = safe { mon_extra(b, false) }
      m.update(info) if info
      X.real_moves(b.moves).each_with_index do |mv, i|
        e = m["moves"][i]
        next if !e
        e["pri"] = safe { priority(b, mv) }
        e["dmg"] = safe { damage_map(battle, b, mv, foes) }
      end
    end
    ret["trainer"] = safe { trainer_info(battle) } if !ret["wild"]
    ret
  end

  def self.mon_extra(b, foe)
    h = { "speed" => b.pbSpeed, "atk" => b.attack, "spa" => b.spatk }
    st = {}
    STAGE_KEYS.each do |s|
      v = b.stages[PBStats.const_get(s[1])].to_i
      st[s[0]] = v if v != 0
    end
    h["stages"] = st
    ab = b.ability.to_i
    h["ability"] = ab > 0 ? { "name" => PBAbilities.getName(ab), "desc" => (pbGetMessage(MessageTypes::AbilityDescs, ab) rescue "") } : nil
    it = b.item.to_i
    h["item"] = it > 0 ? { "name" => X.item_name(it), "desc" => (pbGetMessage(MessageTypes::ItemDescriptions, it) rescue ""),
                           "icon" => X.item_icon(it) } : nil
    h["party_idx"] = b.pokemonIndex if !foe
    if foe
      pk = b.pokemon
      ev = (pk.evYield rescue [])
      h["nature"]   = (PBNatures.getName(pk.nature) rescue nil)
      h["ivs"]      = UI2V.map { |k| pk.iv[k].to_i }
      h["ev_yield"] = UI2V.map { |k| ev[k].to_i }
    end
    h
  end

  def self.field_info(battle)
    w = battle.pbWeather.to_i
    left = battle.weatherduration.to_i
    h = { "weather" => (w > 0 ? WEATHERS[w] || "Weather" : nil), "weather_turns" => (w > 0 ? left : 0),
          "terrain" => nil, "terrain_turns" => 0, "trick_room" => field(battle, :TrickRoom).to_i }
    TERRAINS.each do |t|
      n = (field(battle, t[0]) || 0)
      if n > 0
        h["terrain"] = t[1]
        h["terrain_turns"] = n
      end
    end
    h["sides"] = (0..1).map do |i|
      s = {}
      SIDE_EFFECTS.each do |e|
        v = battle.sides[i].effects[PBEffects.const_get(e)]
        v = (v ? 1 : 0) if v == true || v == false
        s[e.to_s] = v if v.to_i > 0
      end
      s
    end
    h
  end

  def self.trainer_info(battle)
    opp = battle.opponent
    return nil if !opp
    names = (opp.is_a?(Array) ? opp : [opp]).map { |t| (t.fullname rescue "Trainer") }
    active = battle.battlers.select { |b| b && b.pokemon && battle.pbIsOpposing?(b.index) }.map { |b| b.pokemon }
    team = (battle.party2 || []).compact.reject { |pk| pk.egg? }.map do |pk|
      { "name" => pk.name, "level" => pk.level, "icon" => X.mon_icon(pk), "fainted" => pk.hp <= 0,
        "active" => active.any? { |a| a.equal?(pk) } }
    end
    { "names" => names, "team" => team }
  end

  # catching, see PokeBattle_BattleCommon#pbThrowPokeBall
  def self.catch_chances(battle, b)
    out = []
    ($PokemonBag.pockets || []).each do |pocket|
      (pocket || []).each do |slot|
        id = slot[0]
        next if !id || id <= 0 || !pbIsPokeBall?(id)
        pct = safe(false) { catch_pct(battle, b, id) }
        next if pct.nil?
        out.push({ "ball" => X.item_name(id), "id" => X.iid(id), "qty" => slot[1], "icon" => X.item_icon(id), "pct" => pct })
      end
    end
    out.sort_by { |h| [-h["pct"], X.bin(h["ball"])] }
  end

  def self.base_rate(pokemon)
    (MultipleForms.call("rareness", pokemon) rescue nil) || X.dex_byte(pokemon.species, 16)
  end

  # Uranium's own Nuzlocke mode refuses balls in an area you're done with
  def self.nuzlocke_blocks?(b)
    g = $PokemonGlobal
    return false if !(g.nuzlocke rescue false)
    return false if g.nuzlockeshinyclause && b.pokemon.isShiny?
    s = g.nuzlockeMapState($game_map.map_id)
    s == 1 || s == 2
  rescue
    false
  end

  def self.catch_pct(battle, b, ball)
    return 0.0 if nuzlocke_blocks?(b)
    rate = base_rate(b.pokemon)
    return 0.0 if rate == 0
    return 100.0 if DualScreenCheats.catch_all
    rate = BallHandlers.modifyCatchRate(ball, rate, battle, b)
    x = (((b.totalhp * 3 - b.hp * 2) * rate) / (b.totalhp * 3)).floor
    if b.status == PBStatuses::SLEEP || b.status == PBStatuses::FROZEN
      x *= 2
    elsif b.status != 0
      x = (x * 3 / 2).floor
    end
    return 100.0 if x > 255 || BallHandlers.isUnconditional?(ball, battle, b)
    x = 1 if x == 0
    y = 0x000FFFF0 / Math.sqrt(Math.sqrt(0x00FF0000 / x))
    p1 = [y.ceil / 65536.0, 1.0].min
    ((p1 ** 4) * 1000).round / 10.0
  end

  # Who goes first. pbPriority adds these; its Copycat exception never works.
  def self.priority(b, move)
    pri = move.priority.to_i
    pri += 1 if b.hasWorkingAbility(:PRANKSTER) && move.basedamage == 0
    pri += 1 if b.hasWorkingAbility(:GALEWINGS) && type_sym(move.type) == :FLYING
    pri += 4 if b.hasWorkingAbility(:QUICKCHARGE) && b.turncount == 1
    pri
  end

  # damage
  # The type of the move right now. pbType keeps a flag on the move, so put that back.
  # Returns [type, boosted by Aerilate and co]
  def self.move_type(move, user, target)
    had = move.instance_variable_defined?("@powerboost")
    was = had ? move.instance_variable_get("@powerboost") : nil
    t = move.pbType(move.type, user, target)
    [t, move.instance_variable_get("@powerboost")]
  ensure
    if had
      move.instance_variable_set("@powerboost", was)
    elsif move.instance_variable_defined?("@powerboost")
      move.send(:remove_instance_variable, "@powerboost")
    end
  end

  # type modifier, 4 = normal. pbTypeModMessages without the messages and stat boosts.
  def self.typemod(battle, move, type, user, target)
    ts = type_sym(type)
    if !user.hasBypassingAbility
      return 0 if (IMMUNE[ts] || []).any? { |a| target.hasWorkingAbility(a) }
      return 0 if fx(target, :HealBlock) == 0 && (ABSORB[ts] || []).any? { |a| target.hasWorkingAbility(a) }
      return 0 if target.hasWorkingAbility(:BULLETPROOF) && move.canBulletProofBlock?
      return 0 if target.hasWorkingAbility(:SOUNDPROOF) && move.isSoundBased?
    end
    return 0 if target.hasWorkingAbility(:TELEPATHY) && !target.pbIsOpposing?(user.index)
    if ts == :GROUND && target.isAirborne? && !target.hasWorkingItem(:RINGTARGET)
      return 0 if target.hasWorkingAbility(:LEVITATE) && !user.hasBypassingAbility
      return 0 if target.hasWorkingItem(:AIRBALLOON) || fx(target, :MagnetRise) > 0 || fx(target, :Telekinesis) > 0
    end
    mod = move.pbTypeModifier(type, user, target)
    return 0 if target.hasWorkingAbility(:WONDERGUARD) && mod <= 4 && !user.hasBypassingAbility
    case battle.weather
    when PBWeather::PRIMORDIALSEA then return 0 if ts == :FIRE
    when PBWeather::DESOLATELAND then return 0 if ts == :WATER
    when PBWeather::DELTASTREAM
      mod /= 2 if target.pbHasType?(:FLYING) && PBTypes.isSuperEffective?(type, PBTypes::FLYING)
    when PBWeather::FALLOUT
      mod /= 2 if target.pbHasType?(:NUCLEAR) && PBTypes.isSuperEffective?(type, PBTypes::NUCLEAR)
    end
    mod
  end

  # Frost Breath and Glacial Spear always crit
  def self.always_crit?(move, user, target)
    return true if move.function == 0x16C
    return false if move.function != 0xA0
    return false if (target.hasWorkingAbility(:BATTLEARMOR) || target.hasWorkingAbility(:SHELLARMOR)) && !user.hasBypassingAbility
    target.pbOwnSide.effects[PBEffects::LuckyChant] == 0
  end

  # everything that changes the power of the move
  def self.power_mult(battle, move, base, type, boosted, user, target)
    ts = type_sym(type)
    special = move.pbIsSpecial?(type); physical = move.pbIsPhysical?(type)
    m = 0x1000
    m = mul(m, 1.5) if user.hasWorkingAbility(:TECHNICIAN) && base <= 60
    m = mul(m, 1.2) if user.hasWorkingAbility(:IRONFIST) && move.isPunchingMove?
    if boosted && [:AERILATE, :REFRIGERATE, :PIXILATE, :ENERGIZATE, :ATOMIZATE].any? { |a| user.hasWorkingAbility(a) }
      m = mul(m, 1.3)
    end
    m = mul(m, 1.2) if user.hasWorkingAbility(:RECKLESS) && RECKLESS.include?(move.function)
    m = mul(m, 1.5) if user.hasWorkingAbility(:FLAREBOOST) && user.status == PBStatuses::BURN && special
    m = mul(m, 1.5) if user.hasWorkingAbility(:TOXICBOOST) && user.status == PBStatuses::POISON && physical
    if user.hasWorkingAbility(:RIVALRY) && user.gender != 2 && target.gender != 2
      m = mul(m, user.gender == target.gender ? 1.25 : 0.75)
    end
    if user.hasWorkingAbility(:SANDFORCE) && battle.pbWeather == PBWeather::SANDSTORM && [:ROCK, :GROUND, :STEEL].include?(ts)
      m = mul(m, 1.3)
    end
    breaks = user.hasBypassingAbility
    m = mul(m, 0.5) if target.hasWorkingAbility(:HEATPROOF) && ts == :FIRE && !breaks
    m = (m * 1.5).floor if user.hasWorkingAbility(:MEGALAUNCHER) && LAUNCHER.include?(move.id)
    m = (m * 1.5).floor if user.hasWorkingAbility(:STRONGJAW) && JAW.include?(move.id)
    m = mul(m, 1.3) if target.hasWorkingAbility(:TOUGHCLAWS) && move.isContactMove?   # the target, that's how it is in the game
    m = (m * 1.5).floor if user.hasWorkingAbility(:ACCELERATION) && ACCEL.include?(move.id)
    m = (m * 1.3).floor if user.hasWorkingAbility(:SOUNDBOOST) && SOUND.include?(move.id)
    cat = move.instance_variable_get("@category")
    m = mul(m, 0.5) if target.hasWorkingAbility(:FURCOAT) && cat == 0 && !breaks
    m = mul(m, 0.5) if target.hasWorkingAbility(:COLOSSALRESILIENCE) && cat == 1 && !breaks
    m = mul(m, 1.25) if target.hasWorkingAbility(:DRYSKIN) && ts == :FIRE && !breaks
    m = mul(m, 1.3) if user.hasWorkingAbility(:SHEERFORCE) && move.addlEffect > 0
    # held items
    m = mul(m, 1.2) if (ITEM_12[ts] || []).any? { |i| user.hasWorkingItem(i) }
    m = mul(m, 1.2) if PLATES[ts] && user.hasWorkingItem(PLATES[ts])
    m = mul(m, 1.3) if move.function != 0x160 && gem?(user, ts)
    (INCENSE[ts] || []).each { |i| m = mul(m, 1.2) if user.hasWorkingItem(i) }
    m = mul(m, 1.1) if user.hasWorkingItem(:MUSCLEBAND) && physical
    m = mul(m, 1.1) if user.hasWorkingItem(:WISEGLASSES) && special
    m = (m / 2).round if target.hasWorkingItem(:ASSAULTVEST) && special
    LEGEND_ORBS.each do |o|
      m = mul(m, 1.2) if user.hasWorkingItem(o[1]) && isConst?(user.species, PBSpecies, o[0]) && o[2].include?(ts)
    end
    m = move.pbBaseDamageMultiplier(m, user, target)
    # effects
    m = mul(m, 1.5) if fx(user, :MeFirst)
    m = mul(m, 2.0) if fx(user, :Charge) > 0 && ts == :ELECTRIC
    m = mul(m, 1.5) if fx(user, :HelpingHand)
    live = battle.battlers.select { |b| b && !b.isFainted? }
    electric = ts == :ELECTRIC || fx(user, :Electrify)
    m = mul(m, 0.33) if ts == :FIRE && live.any? { |b| b.pbOwnSide.effects[PBEffects::WaterSport] > 0 }
    m = mul(m, 0.33) if electric && live.any? { |b| b.pbOwnSide.effects[PBEffects::MudSport] > 0 }
    if !user.isAirborne?
      m = mul(m, 1.5) if electric && field(battle, :ElectricTerrain) > 0
      m = mul(m, 1.5) if ts == :GRASS && field(battle, :GrassyTerrain) > 0
      m = mul(m, 0.5) if ts == :DRAGON && field(battle, :MistyTerrain) > 0
    end
    m
  end

  def self.gem?(user, ts)
    user.item.to_i > 0 && hasConst?(PBItems, (ts.to_s + "GEM").to_sym) && user.hasWorkingItem((ts.to_s + "GEM").to_sym) ||
      (fx(user, :Electrify) && user.hasWorkingItem(:ELECTRICGEM))
  end

  def self.attack_stat(battle, move, type, user, target, crit)
    ts = type_sym(type)
    special = move.pbIsSpecial?(type); physical = move.pbIsPhysical?(type)
    from = move.function == 0x121 ? target : user        # Foul Play
    atk = special ? from.spatk : from.attack
    stage = from.stages[special ? PBStats::SPATK : PBStats::ATTACK] + 6
    if !target.hasWorkingAbility(:UNAWARE) || user.hasBypassingAbility
      stage = 6 if crit && stage < 6
      atk = (atk * 1.0 * STAGE_MUL[stage] / STAGE_DIV[stage]).floor
    end
    atk = mul(atk, 1.5) if user.hasWorkingAbility(:HUSTLE) && physical
    m = 0x1000
    if battle.internalbattle && battle.pbOwnedByPlayer?(user.index)
      badges = battle.pbPlayer.numbadges
      m = mul(m, 1.1) if physical && badges >= BADGESBOOSTATTACK
      m = mul(m, 1.1) if special && badges >= BADGESBOOSTSPATK
    end
    m = mul(m, 0.5) if target.hasWorkingAbility(:THICKFAT) && [:ICE, :FIRE].include?(ts) && !user.hasBypassingAbility
    if user.hp <= (user.totalhp / 3).floor
      pinch = { :GRASS => :OVERGROW, :FIRE => :BLAZE, :WATER => :TORRENT, :BUG => :SWARM }[ts]
      m = mul(m, 1.5) if pinch && user.hasWorkingAbility(pinch)
    end
    m = mul(m, 1.5) if user.hasWorkingAbility(:GUTS) && user.status != 0 && physical
    if special && (user.hasWorkingAbility(:PLUS) || user.hasWorkingAbility(:MINUS))
      pa = user.pbPartner
      m = mul(m, 1.5) if pa.hasWorkingAbility(:PLUS) || pa.hasWorkingAbility(:MINUS)
    end
    m = mul(m, 0.5) if user.hasWorkingAbility(:DEFEATIST) && user.hp <= (user.totalhp / 2).floor
    m = mul(m, 2.0) if user.hasWorkingAbility(:PUREPOWER) || user.hasWorkingAbility(:HUGEPOWER)
    m = mul(m, 2.0) if user.hasWorkingAbility(:SHARPCORAL)
    sun = battle.pbWeather == PBWeather::SUNNYDAY
    m = mul(m, 1.5) if user.hasWorkingAbility(:SOLARPOWER) && sun && special
    m = mul(m, 1.5) if user.hasWorkingAbility(:FLASHFIRE) && fx(user, :FlashFire) && ts == :FIRE
    m = mul(m, 0.5) if user.hasWorkingAbility(:SLOWSTART) && user.turncount < 5 && physical
    if sun && physical && !target.hasBypassingAbility
      [user, user.pbPartner].each { |b| m = mul(m, 1.5) if b.hasWorkingAbility(:FLOWERGIFT) && isConst?(b.species, PBSpecies, :CHERRIM) }
    end
    sp = user.species
    m = mul(m, 2.0) if physical && user.hasWorkingItem(:THICKCLUB) && (isConst?(sp, PBSpecies, :CUBONE) || isConst?(sp, PBSpecies, :MAROWAK))
    m = mul(m, 2.0) if special && user.hasWorkingItem(:DEEPSEATOOTH) && isConst?(sp, PBSpecies, :CLAMPERL)
    m = mul(m, 2.0) if user.hasWorkingItem(:LIGHTBALL) && isConst?(sp, PBSpecies, :PIKACHU)
    m = mul(m, 1.5) if special && soul_dew?(battle, user)
    m = mul(m, 1.5) if user.hasWorkingItem(:CHOICEBAND) && physical
    m = mul(m, 1.5) if user.hasWorkingItem(:CHOICESPECS) && special
    (atk * m * 1.0 / 0x1000).round
  end

  def self.soul_dew?(battle, b)
    b.hasWorkingItem(:SOULDEW) && (isConst?(b.species, PBSpecies, :LATIAS) || isConst?(b.species, PBSpecies, :LATIOS)) &&
      !battle.rules["souldewclause"]
  end

  def self.defense_stat(battle, move, type, user, target, crit)
    special = move.pbIsSpecial?(type); physical = move.pbIsPhysical?(type)
    psyshock = move.function == 0x122
    spdef = (special && !psyshock) || (psyshock && field(battle, :WonderRoom) > 0)
    d = spdef ? target.spdef : target.defense
    stage = target.stages[spdef ? PBStats::SPDEF : PBStats::DEFENSE] + 6
    if !user.hasWorkingAbility(:UNAWARE) || user.hasBypassingAbility
      stage = 6 if move.function == 0xA9            # Chip Away
      stage = 6 if crit && stage > 6
      d = (d * 1.0 * STAGE_MUL[stage] / STAGE_DIV[stage]).floor
    end
    d = mul(d, 1.5) if spdef && battle.pbWeather == PBWeather::SANDSTORM && target.pbHasType?(:ROCK)
    m = 0x1000
    if battle.internalbattle && battle.pbOwnedByPlayer?(target.index)
      badges = battle.pbPlayer.numbadges
      m = mul(m, 1.1) if physical && badges >= BADGESBOOSTDEFENSE
      m = mul(m, 1.1) if special && badges >= BADGESBOOSTSPDEF
    end
    m = mul(m, 1.5) if target.hasWorkingAbility(:MARVELSCALE) && target.status > 0 && physical
    m = mul(m, 0.5) if target.hasWorkingAbility(:SHARPCORAL)
    if special && battle.pbWeather == PBWeather::SUNNYDAY && !target.hasBypassingAbility
      [target, target.pbPartner].each { |b| m = mul(m, 1.5) if b.hasWorkingAbility(:FLOWERGIFT) && isConst?(b.species, PBSpecies, :CHERRIM) }
    end
    m = mul(m, 1.5) if target.hasWorkingItem(:EVIOLITE) && evolves?(target.species)
    m = mul(m, 2.0) if special && target.hasWorkingItem(:DEEPSEASCALE) && isConst?(target.species, PBSpecies, :CLAMPERL)
    m = mul(m, 2.0) if physical && target.hasWorkingItem(:METALPOWDER) && isConst?(target.species, PBSpecies, :DUPLICAT) && !fx(target, :Transform)
    m = mul(m, 1.5) if special && soul_dew?(battle, target)
    (d * m * 1.0 / 0x1000).round
  end

  def self.evolves?(sp)
    @evolves ||= {}
    @evolves[sp] = !(pbGetEvolvedFormData(sp) || []).empty? if !@evolves.has_key?(sp)
    @evolves[sp]
  end

  def self.weather_mult(battle, ts)
    case battle.pbWeather
    when PBWeather::SUNNYDAY then { :FIRE => 1.5, :WATER => 0.5 }[ts]
    when PBWeather::RAINDANCE then { :FIRE => 0.5, :WATER => 1.5 }[ts]
    when PBWeather::THUNDERSTORM then { :ELECTRIC => 1.5 }[ts]
    end
  end

  # what comes after type effectiveness: screens, Multiscale, Life Orb, berries...
  def self.final_mult(battle, move, type, tm, crit, user, target)
    ts = type_sym(type)
    special = move.pbIsSpecial?(type); physical = move.pbIsPhysical?(type)
    breaks = user.hasBypassingAbility
    m = 0x1000
    if !crit && !NO_REFLECT.include?(move.function) && !user.hasWorkingAbility(:INFILTRATOR)
      side = target.pbOwnSide.effects
      cut = target.pbPartner.isFainted? ? 0.5 : 0.66
      # Uranium's Reflect only works against Psyshock
      m = mul(m, cut) if side[PBEffects::Reflect] > 0 && physical && move.function == 0x122
      m = mul(m, cut) if side[PBEffects::LightScreen] > 0 && special && move.function != 0x122
    end
    m = mul(m, 0.5) if target.hasWorkingAbility(:MULTISCALE) && target.hp == target.totalhp && !breaks
    m = mul(m, 2.0) if target.hasWorkingAbility(:TINTEDLENS) && tm < 4
    m = mul(m, 0.75) if target.pbPartner.hasWorkingAbility(:FRIENDGUARD) && !breaks
    m = mul(m, 1.5) if user.hasWorkingAbility(:SNIPER) && crit
    m = mul(m, 0.75) if (target.hasWorkingAbility(:SOLIDROCK) || target.hasWorkingAbility(:FILTER)) && tm > 4 && !breaks
    if user.hasWorkingItem(:METRONOME)
      n = fx(user, :Metronome)
      m = mul(m, n > 4 ? 2.0 : 1.0 + n * 0.2)
    end
    m = mul(m, 1.2) if user.hasWorkingItem(:EXPERTBELT) && tm > 4
    m = mul(m, 1.3) if user.hasWorkingItem(:LIFEORB)
    m = mul(m, 2) if fx(target, :Minimize) && MINIMIZE.any? { |x| isConst?(move.id, PBMoves, x) }
    if !user.hasWorkingAbility(:UNNERVE) && !user.pbPartner.hasWorkingAbility(:UNNERVE)
      m = mul(m, 0.5) if tm > 4 && BERRIES[ts] && target.hasWorkingItem(BERRIES[ts])
      m = mul(m, 0.5) if ts == :NORMAL && target.hasWorkingItem(:CHILANBERRY)
    end
    move.pbModifyDamage(m, user, target)
  end

  # One hit. roll: 85..100. power is set for the later hits of Triple Kick and Parental Bond.
  def self.one_hit(battle, move, user, target, roll, tm, type, boosted, crit, power = nil, half = false)
    ts = type_sym(type)
    base = power || move.pbBaseDamage(move.basedamage, user, target)
    base = (base * power_mult(battle, move, base, type, boosted, user, target) * 1.0 / 0x1000).round
    atk = attack_stat(battle, move, type, user, target, crit)
    if (battle.pbCheckGlobalAbility(:FAIRYAURA) && ts == :FAIRY) || (battle.pbCheckGlobalAbility(:DARKAURA) && ts == :DARK)
      base = battle.pbCheckGlobalAbility(:AURABREAK) ? (base * 2 / 3).floor : (base * 4 / 3).floor
    end
    base = (base * 0.5).floor if half
    dfn = [defense_stat(battle, move, type, user, target, crit), 1].max
    dmg = (((2.0 * user.level / 5 + 2).floor * base * atk / dfn).floor / 50).floor + 2
    dmg = mul(dmg, 0.75) if move.pbTargetsAll?(user)
    w = weather_mult(battle, ts)
    dmg = mul(dmg, w) if w
    dmg = mul(dmg, 1.5) if crit
    dmg = (dmg * roll / 100.0).floor
    if stab?(move, type, user)
      dmg = mul(dmg, user.hasWorkingAbility(:ADAPTABILITY) ? 2 : 1.5)
    end
    dmg = (dmg * tm / 4.0).round
    if user.status == PBStatuses::BURN && move.pbIsPhysical?(type) && !user.hasWorkingAbility(:GUTS) && move.function != 0x7E
      dmg = mul(dmg, 0.5)
    end
    dmg = 1 if dmg < 1
    (dmg * final_mult(battle, move, type, tm, crit, user, target) * 1.0 / 0x1000).round
  end

  def self.stab?(move, type, user)
    return true if user.pbHasType?(type)
    return true if user.hasWorkingAbility(:PROTEAN) && move.type == type      # it gets the type first
    user.hasWorkingAbility(:ELEMENTALIST) && [:FIRE, :ELECTRIC, :WATER].include?(type_sym(type))
  end

  # {"min", "max", "hits" => [lo, hi], "immune"}, nil if unknown
  def self.damage(battle, user, target, move)
    return nil if move.basedamage == 0 || UNKNOWN.include?(move.function)
    type, boosted = move_type(move, user, target)
    tm = typemod(battle, move, type, user, target)
    return { "min" => 0, "max" => 0, "immune" => true } if tm == 0
    case move.function
    when 0x6A then return same(20)
    when 0x6B then return same(40)
    when 0x6C then return same([(target.hp / 2).floor, 1].max)
    when 0x6D then return same(user.level)
    end
    crit = always_crit?(move, user, target)
    run = proc { |roll, power, half| one_hit(battle, move, user, target, roll, tm, type, boosted, crit, power, half) }
    lo = nil; hi = nil; hits = nil
    case move.function
    when 0xBD, 0xBE                                       # Double Kick, Twineedle
      lo = run.call(85, nil, false) * 2; hi = run.call(100, nil, false) * 2; hits = [2, 2]
    when 0xBF                                             # Triple Kick
      b = move.basedamage
      lo = run.call(85, b, false)
      hi = [b, b * 2, b * 3].inject(0) { |s, pw| s + run.call(100, pw, false) }
      hits = [1, 3]
    when 0xC0                                             # Fury Attack
      few = user.hasWorkingAbility(:SKILLLINK) ? 5 : 2
      lo = run.call(85, nil, false) * few; hi = run.call(100, nil, false) * 5; hits = [few, 5]
    else
      lo = run.call(85, nil, false); hi = run.call(100, nil, false)
      if parental_bond?(battle, move, user)
        lo += run.call(85, nil, true); hi += run.call(100, nil, true); hits = [2, 2]
      end
    end
    h = { "min" => lo, "max" => hi }
    h["hits"] = hits if hits
    h
  end

  def self.same(n); { "min" => n, "max" => n }; end

  def self.parental_bond?(battle, move, user)
    return false if !user.hasWorkingAbility(:PARENTALBOND) || move.pbIsMultiHit
    return false if move.pbTargetsAll?(user) && battle.doublebattle
    # two-turn moves don't get it. pbTwoTurnAttack isn't safe to call, so go by function code.
    return false if (0xC3..0xCE).include?(move.function.to_i) || move.function == 0x14D
    ![0xF7, 0xE0, 0xE1].include?(move.function)
  end

  def self.damage_map(battle, user, move, targets)
    return nil if move.basedamage == 0
    h = {}
    targets.each do |t|
      d = safe(false) { damage(battle, user, t, move) }
      h[t.index.to_s] = d if d
    end
    h
  end

  # a foe's move, also against the rest of your party (for switching)
  def self.move_entry(battle, b, m, mine)
    e = X.move_info(m)
    e.delete("desc")
    e["pri"]  = safe(false) { priority(b, m) }
    e["stab"] = b.pbHasType?(m.type) ? true : false
    e["dmg"]  = safe(false) { damage_map(battle, b, m, mine) }
    if m.basedamage > 0
      e["party_eff"] = $Trainer.party.map { |pk| (X.effectiveness(m.type, [pk.type1, pk.type2]) rescue 1) }
    end
    e
  end
end
