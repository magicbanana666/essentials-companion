# Battle trainers again, and let them grow with your party.
# Same file for Fire Ash, Infinite Fusion (Kanto + Hoenn) and Uranium.
# Has to load after the companion plugin of the game.
#
# Talk to a trainer you already beat: after the usual line you get "Battle again?".
# Only the battle is run again, never the rest of the event, so no second badge or item.
# With growing on, the team goes up to your level, evolves and gets better moves.
# First battles are never changed. Infinite Fusion's own rematches grow too.
# Settings are kept in DualScreen/rebattle.json.
#
# Uranium might run on Ruby 1.8, so: no "a: 1", no ->, no &., no &:sym, ASCII only.
module DualScreenRebattle
  FILE = DualScreenExport::DIR + "/rebattle.json"
  OLD = !defined?(GameData)                # Uranium: numbered species, PBMoves...
  GAME = defined?(DualScreenExport::GAME_ID) ? DualScreenExport::GAME_ID.to_s : "fireash"

  CALL = /pb(?:Double|Triple)?TrainerBattle\s*\(/
  TYPE = /[\(,]\s*(?:(?:::)?PBTrainers::|:)(\w+)\s*,\s*["']/
  # battle rules an event sets just before the battle
  RULES = /\A\s*(?:setBattleRule|PokemonSelection\.choose)\b/
  # evil teams, story rivals, and Pokemon that are "trainers" in the game data
  STORY = /TEAM_?[A-Z]|ROCKET|\ARIVAL|NUCLEAR|\ATOTEM|\ALEGEND|\A[GDE]MAX_/
  BOSS = /\A(?:LEADER|ELITE|CHAMPION)/
  # a talk page that does something itself: item, trade, shop, service, question
  BUSY = /ReceiveItem|StoreItem|ItemBall|AddPokemon|AddToParty|StartTrade|PokemonMart|ConfirmMessage|DayCare|ChoosePokemon|ChooseAble|HallOfFame/i
  EXCLUDE_MAPS = { "fireash" => [141, 151, 214, 881, 959] }   # facilities with their own rules
  # story battles whose opponent keeps talking afterwards ("map:event")
  EXCLUDE = { "fireash" => [
    "31:5", "31:6",                                    # own rematch by phone
    "33:14", "457:8", "513:9", "651:8", "748:3", "764:43",   # rivals, Rose
    "274:129", "312:2", "351:3", "351:4", "514:16", "591:102", "930:1", "930:2",
    "931:1", "963:4", "969:63", "322:8"                 # tournaments, services, contests
  ] }
  # evolutions without a level (stones, trade, friendship...): from this level on
  EVOLVE_BASIC = 30
  EVOLVE_STAGE1 = 40

  @on = false
  @grow = false
  @loaded = false
  @running = false
  @grow_now = false

  class << self
    attr_accessor :running, :grow_now
  end

  module_function

  # Options
  def load_options
    return if @loaded
    @loaded = true
    return if !File.exist?(FILE)
    s = File.open(FILE, "rb") { |f| f.read }
    @on = !!(s =~ /"on"\s*:\s*true/)
    @grow = !!(s =~ /"grow"\s*:\s*true/)
  rescue
  end

  def on?; load_options; @on; end
  def grow?; load_options; @on && @grow; end
  def state; load_options; { "on" => @on, "grow" => @grow }; end

  # { "op" => "rebattle", "on" => true } / { "op" => "grow", ... } from the app
  def command(cmd)
    load_options
    value = cmd["on"] ? true : false
    if cmd["op"] == "grow"
      @grow = value
      msg = value ? "Trainers grow with your party in rebattles" : "Trainers keep their normal team"
    else
      @on = value
      msg = value ? "Rebattle on: talk to a trainer you have beaten" : "Rebattle off"
    end
    DualScreenExport.write_file(FILE, DualScreenExport.json(state))
    msg
  end

  def guard(default = nil)
    yield
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset" || e.class.name == "Hangup"
    (DualScreenExport.log_error(e) rescue nil)
    default
  end

  # Reading the event
  def script_at(list, i)
    s = list[i].parameters[0].to_s
    j = i + 1
    while list[j] && list[j].code == 655
      s += "\n" + list[j].parameters[0].to_s
      j += 1
    end
    s
  end

  def script_of(list, i)
    c = list[i]
    return c.parameters[1].to_s if c.code == 111 && c.parameters[0] == 12
    return script_at(list, i) if c.code == 355
    nil
  end

  # just "pbTrainerBattle(...)" out of a longer condition; nil when the trainer is
  # not written out (computed battles can't be repeated)
  def call_text(s)
    from = s.index(CALL)
    return nil if !from
    depth = 0; quote = nil; i = s.index("(", from)
    while i < s.length
      ch = s[i, 1]
      if quote
        if ch == "\\"
          i += 1
        elsif ch == quote
          quote = nil
        end
      elsif ch == "\"" || ch == "'"
        quote = ch
      elsif ch == "("
        depth += 1
      elsif ch == ")"
        depth -= 1
        if depth == 0
          call = s[from..i]
          return nil if call !~ TYPE
          return defined?(::PBTrainers) ? call : call.gsub(/(?:::)?PBTrainers::/, ":")
        end
      end
      i += 1
    end
    nil
  end

  # [index, call] of every battle in a list of event commands
  def battle_calls(list)
    ret = []
    list.each_index do |i|
      s = script_of(list, i)
      call = s ? call_text(s) : nil
      ret.push([i, call]) if call
    end
    ret
  end

  # Marks these commands leave behind: "A" (own self switch), 12 (game switch),
  # [5, 3] (variable 5 became 3; nil = changed in another way)
  def marks(commands, event_id)
    ret = []
    commands.each_index do |i|
      c = commands[i]; par = c.parameters
      case c.code
      when 123 then ret.push(par[0]) if par[1] == 0
      when 121 then (par[0]..par[1]).each { |n| ret.push(n) } if par[2] == 0
      when 122
        (par[0]..par[1]).each { |n| ret.push([n, (par[2] == 0 && par[3] == 0) ? par[4] : nil]) }
      when 355   # only the event's own: many events also set one on another event
        script_at(commands, i).scan(/pbSetSelfSwitch\(\s*(\d+)\s*,\s*["'](\w)["']\s*,\s*true/) do |m|
          ret.push(m[1]) if m[0].to_i == event_id
        end
      end
    end
    ret.uniq
  end

  # the commands that only run after winning the battle at index i
  def win_commands(list, i)
    rest = list[(i + 1)..-1]
    return rest if list[i].code != 111
    ret = []
    part = :won
    leaves = false      # "if you lose: stop the event": everything after it means a win too
    rest.each do |c|
      if c.indent <= list[i].indent && part != :after
        part = c.code == 411 ? :lost : :after
        break if part == :after && !leaves
      end
      leaves = true if part == :lost && c.code == 115
      ret.push(c) if part != :lost
    end
    ret
  end

  # is a switch really on, and not one of the temporary "s:tsOn?" ones?
  def lasting_on?(sw, map_id, event_id)
    return $game_self_switches[[map_id, event_id, sw]] == true if sw.is_a?(String)
    return false if $data_system && $data_system.switches[sw].to_s =~ /\As:/
    $game_switches[sw] == true
  end

  # Does the page that is active now depend on something winning this battle did?
  def shown_by_win?(c, set, map_id, event_id)
    need = []
    need.push(c.switch1_id) if c.switch1_valid
    need.push(c.switch2_id) if c.switch2_valid
    return true if (need & set).any? { |s| lasting_on?(s, map_id, event_id) }
    c.variable_valid && set.any? do |v|
      v.is_a?(Array) && v[0] == c.variable_id && (v[1].nil? || v[1] >= c.variable_value)
    end
  end

  # The page with the battle this trainer lost last, or nil. Winning leaves a mark
  # (a self switch, else the switch or variable the active page needs): it must be on.
  def beaten_page(pages, now, map_id, event_id)
    at = nil
    pages.each_index { |i| at = i if pages[i].equal?(now) }
    return nil if !at || at == 0
    (at - 1).downto(0) do |k|
      calls = battle_calls(pages[k].list)
      next if calls.empty?
      set = []
      calls.each { |i, _| set |= marks(win_commands(pages[k].list, i), event_id) }
      own = set.select { |s| s.is_a?(String) }
      c = now.condition
      if pages[k].graphic.character_name != now.graphic.character_name
        # another look is fine right after the battle; otherwise it's somebody else by now
        next if !c.self_switch_valid || !own.include?(c.self_switch_ch)
      end
      if own.empty?
        return pages[k] if shown_by_win?(c, set, map_id, event_id)
      else
        return pages[k] if own.any? { |s| lasting_on?(s, map_id, event_id) }
      end
    end
    nil
  end

  # Is this talk page more than talk? Then our question would get in the way, or
  # the game has its own rematch there.
  def busy?(list)
    list.each_index do |i|
      c = list[i]
      return true if c.code == 102 || c.code == 201 || c.code == 302
      return true if c.code == 117 && c.parameters[0] == 200 && GAME =~ /infinitefusion/ && hoenn?
      s = script_of(list, i)
      return true if s && (s =~ BUSY || s =~ /TrainerBattle|postBattleActionsMenu/)
    end
    false
  end

  def hoenn?; (Settings::GAME_ID == :IF_HOENN) rescue false; end

  # Which battle: a page can hold several, chosen by a variable or a switch
  def condition_met?(par)
    if par[0] == 0
      return ($game_switches[par[1]] ? true : false) == (par[2] == 0)
    elsif par[0] == 1
      a = $game_variables[par[1]].to_i
      b = par[2] == 0 ? par[3].to_i : $game_variables[par[3]].to_i
      case par[4]
      when 0 then return a == b
      when 1 then return a >= b
      when 2 then return a <= b
      when 3 then return a > b
      when 4 then return a < b
      else return a != b
      end
    end
    true
  end

  # do the switch / variable branches around command number "at" hold?
  def reachable?(list, at)
    ind = list[at].indent
    other = false
    (at - 1).downto(0) do |i|
      c = list[i]
      next if c.indent >= ind
      if c.code == 411
        other = true
        ind = c.indent + 1
      elsif c.code == 111
        known = c.parameters[0] == 0 || c.parameters[0] == 1
        return false if known && condition_met?(c.parameters) == other
        ind = c.indent
        other = false
      end
    end
    true
  end

  # { "call", "rules" } or nil
  def plan(page)
    list = page.list
    hit = battle_calls(list).find { |i, _| reachable?(list, i) }
    return nil if !hit
    rules = []
    (0...hit[0]).each do |i|
      next if list[i].code != 355 || !reachable?(list, i)
      script_at(list, i).split("\n").each { |l| rules.push(l.strip) if l =~ RULES }
    end
    { "call" => hit[1], "rules" => rules }
  end

  def trainer_types(call); call.scan(TYPE).flatten; end

  # started by the player: pressing A (or bumping into them, when they don't look around)
  def talk?(event)
    event.trigger == 0 || (event.trigger == 2 && event.name.to_s !~ /trainer\(/i)
  end

  # everything needed to battle this event's trainer again, or nil
  def offer(event, map_id)
    return nil if !on? || !event || !talk?(event)
    now = event.instance_variable_get(:@page)
    return nil if !now || now.graphic.character_name.to_s == ""
    return nil if (EXCLUDE_MAPS[GAME] || []).include?(map_id)
    return nil if (EXCLUDE[GAME] || []).include?("#{map_id}:#{event.id}")
    page = beaten_page(event.instance_variable_get(:@event).pages, now, map_id, event.id)
    return nil if !page || busy?(now.list)
    pl = plan(page)
    return nil if !pl || trainer_types(pl["call"]).any? { |t| t =~ STORY }
    pl
  end

  def event_on(map_id, id)
    map = $game_map && $game_map.map_id == map_id ? $game_map : ($MapFactory.getMap(map_id) rescue nil)
    map ? map.events[id] : nil
  end

  # the trainer's own commands, followed by our question
  def extended(list, event_id, map_id)
    return list if !on? || @running || !list || !event_id || event_id <= 0
    map_id = map_id || $game_map.map_id
    ev = event_on(map_id, event_id)
    return list if !ev || !list.equal?(ev.list) || !offer(ev, map_id)
    ask = RPG::EventCommand.new(355, 0, ["DualScreenRebattle.ask(self, #{map_id}, #{event_id})"])
    list[0...-1] + [ask, list[-1]]
  end

  # The battle. "int" is the running interpreter: the call is made from there,
  # exactly like the event does.
  def yes?(text); OLD ? Kernel.pbConfirmMessage(text) : pbConfirmMessage(text); end

  def ask(int, map_id, event_id)
    pl = guard { offer(event_on(map_id, event_id), map_id) }
    return false if !pl || !yes?(_INTL("Battle again?"))
    double = pl["rules"].any? { |r| r =~ /double/i } || pl["call"] =~ /DoubleTrainerBattle|,\s*true\b/
    if double && !OLD && !(pbCanDoubleBattle? rescue true)
      pbMessage(_INTL("You need at least two Pokemon that can battle."))
      return false
    end
    battle(int, pl)
  end

  def battle(int, pl)
    choose = pl["rules"].any? { |r| r =~ /PokemonSelection/ }
    @running = true
    @grow_now = grow?
    begin
      pl["rules"].each do |r|
        ok = int.instance_eval(r)
        return false if r =~ /PokemonSelection/ && ok == false
      end
      int.instance_eval(pl["call"])
    ensure
      @running = false
      @grow_now = false
      ($PokemonTemp.clearBattleRules rescue nil)
      (PokemonSelection.restore rescue nil) if choose
    end
  end

  # Growing trainers
  def egg?(pk); OLD ? pk.eggsteps.to_i > 0 : pk.egg?; end
  def max_level; OLD ? PBExperience::MAXLEVEL : GameData::GrowthRate.max_level; end

  # your level: the average of your three strongest; bosses match your strongest
  def party_level(boss)
    lv = ($Trainer.party || []).select { |p| p && !egg?(p) }.map { |p| p.level }.sort.reverse
    return 0 if lv.empty?
    return lv[0] if boss
    top = lv[0, 3]
    (top.inject(0) { |a, b| a + b } / top.length.to_f).round
  end

  # the game's own rematch (Infinite Fusion Kanto switches this on around it)
  def own_rematch?
    defined?(::SWITCH_IS_REMATCH) && $game_switches[::SWITCH_IS_REMATCH] ? true : false
  end

  # trainer: NPCTrainer, or [trainer, items, party] in Uranium
  def on_load(trainer)
    return if !trainer || !(@grow_now || (grow? && own_rematch?))
    old = trainer.is_a?(Array)
    party = (old ? trainer[2] : trainer.party).compact
    return if party.empty?
    who = old ? trainer[0] : trainer
    type = old ? (PBTrainers.constants.find { |c| PBTrainers.const_get(c) == who.trainertype } rescue "") : who.trainer_type
    ace = party.map { |p| p.level }.max
    up = party_level(type.to_s =~ BOSS) - ace
    return if up <= 0                       # never weaker than the original
    party = party.map { |p| p.clone } if !old   # Hoenn hands over the team it keeps in the save
    seed = 0
    who.name.to_s.each_byte { |b| seed += b }
    party.each_with_index { |pk, i| OLD ? grow_old(pk, up, seed + i) : grow_new(pk, up, seed + i) }
    old ? trainer[2] = party : trainer.party = party
  end

  def level_method?(how)
    how =~ /\ALevel|\A(?:Silcoon|Cascoon|Ninjask|Hitmon|AttackGreater|AtkDefEqual|DefenseGreater)/
  end

  # evos: [species, method name, parameter]
  def pick_evolution(pk, evos, stage1, seed, male, female)
    free = pk.level >= (stage1 ? EVOLVE_STAGE1 : EVOLVE_BASIC)
    ok = evos.select do |to, how, par|
      if how == "Shedinja" || how =~ /\A(?:None|Unknown|Custom|TypeNuclear)/ then false
      elsif how =~ /Female\z/ && !female then false
      elsif how =~ /[a-z]Male\z/ && !male then false
      elsif level_method?(how) && par.is_a?(Integer) then pk.level >= par
      else free
      end
    end
    ok.empty? ? nil : ok[seed % ok.length][0]
  end

  # recharge, two-turn, exploding, only while asleep, focus punch, last resort...
  AWKWARD = ["0E0", "0C2", "0C3", "0C4", "0C5", "0C6", "0C7", "0C8", "0CD", "0DE", "10F", "011", "115", "125", "0E1", "0E7"]

  # info: [damage, accuracy, type, category (0 physical, 1 special, 2 status), function]
  def move_score(info, types, atk, spatk)
    dmg, acc, type, cat, func = info
    return 0 if dmg <= 1 || cat == 2 || AWKWARD.include?(func)
    acc = 100 if acc == 0
    dmg * acc / 100.0 * (cat == 0 ? atk : spatk) / [atk, spatk, 1].max * (types.include?(type) ? 1.5 : 1)
  end

  # Three attacks of different types + the newest status move. The moves it already
  # has count too. learned: move ids, oldest first. The block gives a move's info.
  def pick_moves(own, learned, types, atk, spatk)
    info = {}
    (own + learned).uniq.each { |id| info[id] = yield(id) }
    score = {}
    info.each { |id, d| score[id] = move_score(d, types, atk, spatk) }
    picks = []; used = []
    info.keys.select { |id| score[id] > 0 }.sort_by { |id| [-score[id], id.to_s] }.each do |id|
      next if used.include?(info[id][2]) || picks.length >= 3
      picks.push(id); used.push(info[id][2])
    end
    status = (learned.reverse + own).find { |id| info[id][3] == 2 }
    picks.push(status) if status
    (learned.reverse + own).uniq.each { |id| picks.push(id) if picks.length < 4 && !picks.include?(id) }
    picks[0, 4]
  end

  # ---- Fire Ash, Infinite Fusion (Essentials v19)
  def grow_new(pk, up, seed)
    return if (pk.shadowPokemon? rescue false)
    pk.level = [pk.level + up, max_level].min
    4.times do                              # a fusion evolves twice as often
      data = pk.species_data
      evos = data.get_evolutions(true).select { |e| (GameData::Species.get(e[0]) rescue nil) }
      evos = evos.map { |e| [e[0], e[1].to_s, e[2]] }
      stage1 = (data.get_previous_species != data.species rescue false)
      to = pick_evolution(pk, evos, stage1, seed, pk.male?, pk.female?)
      break if !to
      pk.species = to
      pk.pif_sprite = nil if pk.respond_to?(:pif_sprite=)
    end
    iv = [pk.level / 2, Pokemon::IV_STAT_LIMIT].min      # as for a normal trainer of that level
    ev = [pk.level * 3 / 2, Pokemon::EV_LIMIT / 6].min
    low = pk.ev.values.inject(0) { |a, b| a + b.to_i } < ev * 6
    GameData::Stat.each_main do |s|
      pk.iv[s.id] = [pk.iv[s.id].to_i, iv].max
      pk.ev[s.id] = ev if low
    end
    base = pk.baseStats
    learned = pk.getMoveList.select { |m| m[0] <= pk.level }.map { |m| m[1] }
    picks = pick_moves(pk.moves.map { |m| m.id }, learned, [pk.type1, pk.type2], base[:ATTACK], base[:SPECIAL_ATTACK]) do |id|
      m = GameData::Move.get(id)
      [m.base_damage.to_i, m.accuracy.to_i, m.type, m.category, m.function_code.to_s]
    end
    if !picks.empty?
      pk.moves.clear
      picks.each { |id| pk.moves.push(Pokemon::Move.new(id)) }
    end
    pk.calc_stats
    pk.heal
  end

  # ---- Uranium (Essentials v16/v17)
  def grow_old(pk, up, seed)
    return if (pk.isShadow? rescue false)
    pk.level = [pk.level + up, max_level].min
    2.times do
      evos = pbGetEvolvedFormData(pk.species).select { |e| e[2].to_i > 0 }
      evos = evos.map { |e| [e[2], PBEvolution::EVONAMES[e[0]].to_s, e[1]] }
      to = pick_evolution(pk, evos, pbGetPreviousForm(pk.species) != pk.species, seed, pk.isMale?, pk.isFemale?)
      break if !to
      lv = pk.level
      plain = pk.name == PBSpecies.getName(pk.species)
      pk.species = to
      pk.level = lv                         # the new species can have another growth rate
      pk.name = PBSpecies.getName(to) if plain
    end
    iv = [pk.level / 2, 31].min
    ev = [pk.level * 3 / 2, 85].min
    (0...6).each do |i|
      pk.iv[i] = [pk.iv[i].to_i, iv].max
      pk.ev[i] = [pk.ev[i].to_i, ev].max
    end
    base = pk.baseStats
    own = pk.moves.map { |m| m ? m.id : 0 }.select { |id| id > 0 }
    learned = pk.getMoveList.select { |m| m[0] <= pk.level }.map { |m| m[1] }
    picks = pick_moves(own, learned, [pk.type1, pk.type2], base[1], base[4]) do |id|
      m = PBMoveData.new(id)
      [m.basedamage.to_i, m.accuracy.to_i, m.type, m.category, sprintf("%03X", m.function)]
    end
    (0...4).each { |i| pk.moves[i] = PBMove.new(picks[i] || 0) } if !picks.empty?
    pk.calcStats
    pk.heal
  end
end

# Hooks
DualScreenHooks.register("Interpreter", :setup) do |int, orig, args, blk|
  list = args[0]
  args[0] = DualScreenRebattle.guard(list) { DualScreenRebattle.extended(list, args[1], args[2]) }
  int.send(orig, *args, &blk)
end

# a beaten trainer with nothing to say can't be talked to: the game skips empty pages
DualScreenHooks.register("Game_Event", :start) do |event, orig, args, blk|
  if DualScreenRebattle.on? && event.trigger == 0 && event.list && event.list.size <= 1
    map = (event.map.map_id rescue event.instance_variable_get(:@map_id))
    event.instance_variable_set(:@starting, true) if DualScreenRebattle.guard { DualScreenRebattle.offer(event, map) }
  end
  event.send(orig, *args, &blk)
end

# a trainer nearby who hasn't been beaten yet must not join a rebattle
DualScreenHooks.register("Game_Player", :pbTriggeredTrainerEvents) do |player, orig, args, blk|
  DualScreenRebattle.running ? [] : player.send(orig, *args, &blk)
end

# Infinite Fusion Hoenn: the rematch from its own trainer menu (it keeps the trainer's
# team in the save; story battles don't come through here)
DualScreenHooks.register("Object", :generateTrainerRematch) do |obj, orig, args, blk|
  begin
    DualScreenRebattle.grow_now = DualScreenRebattle.grow?
    obj.send(orig, *args, &blk)
  ensure
    DualScreenRebattle.grow_now = false
  end
end

Events.onTrainerPartyLoad += proc { |_sender, e|
  DualScreenRebattle.guard { DualScreenRebattle.on_load(e.is_a?(Array) ? e[0] : e) }
}
