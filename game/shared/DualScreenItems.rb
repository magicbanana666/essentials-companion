# Use items from the companion app, in battle and on the overworld.
# Same file for Fire Ash, Infinite Fusion (Kanto + Hoenn) and Uranium.
# Has to load after the companion plugin of the game.
#
# battle_use waits for the "What will X do?" menu and then goes through the game's own
# Bag command, so the game still decides what is allowed and it costs a turn as usual.
# bag_use / bag_give / bag_take work while you walk around.
# DualScreen/bag.json tells the app what every item can do.
#
# Uranium might run on Ruby 1.8, see DualScreenRebattle.rb.
module DualScreenItems
  FILE = DualScreenExport::DIR + "/bag.json"
  OLD = !defined?(GameData)
  MAX_AGE = 60          # seconds: an older tap is not carried out any more

  @pending = nil
  @menu = false
  @frame = 0
  @written = false

  # stands in for the bag screen while the game checks the item
  class Messages
    def initialize(battle); @battle = battle; end
    def pbDisplay(msg, *_args); @battle.pbDisplay(msg); end
    def pbConfirm(msg, *_args); @battle.pbDisplayConfirm(msg); end
    def method_missing(*_args); nil; end
  end

  def self.guard
    yield
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset" || e.class.name == "Hangup"
    (DualScreenExport.log_error(e) rescue nil)
    nil
  end

  # What can an item do?
  #   "b" in battle:  "ball", "mon", "move" (Ether), "self" (X Attack), "go"
  #   "w" overworld:  "mon" (pick a Pokemon in the app), "pick" (in the game), "go"
  #   "h" can be held
  def self.info(id)
    h = {}
    if OLD
      data = $ItemData[id]
      case data[ITEMBATTLEUSE]
      when 1, 3 then h["b"] = "mon" if ItemHandlers.hasBattleUseOnPokemon(id)
      when 2, 4 then h["b"] = pbIsPokeBall?(id) ? "ball" : "self" if ItemHandlers.hasBattleUseOnBattler(id)
      end
      case data[ITEMUSE]
      when 1, 3, 4, 5 then h["w"] = "pick"
      when 2 then h["w"] = "go"
      end
      h["h"] = true if !pbIsImportantItem?(id)
    else
      it = GameData::Item.get(id)
      case it.battle_use
      when 1, 6 then h["b"] = "mon"
      when 2, 7 then h["b"] = "move"
      when 3, 8 then h["b"] = "self"
      when 4, 9 then h["b"] = "ball"
      when 5, 10 then h["b"] = "go"
      end
      if it.is_machine? || it.field_use == 1 || it.field_use == 5 then h["w"] = "mon"
      elsif it.field_use == 2 || ItemHandlers.hasOutHandler(it.id) then h["w"] = "go"
      end
      h["h"] = true if (it.can_hold? rescue !it.is_important?)
    end
    h
  end

  def self.write_items
    @written = true
    items = {}
    if OLD
      (1..PBItems.maxValue).each do |i|
        h = $ItemData[i] ? (info(i) rescue {}) : {}
        items[DualScreenExport.iid(i)] = h if !h.empty?
      end
    else
      GameData::Item.each do |it|
        h = (info(it.id) rescue {})
        items[it.id.to_s] = h if !h.empty?
      end
    end
    DualScreenExport.write_file(FILE, DualScreenExport.json({ "items" => items }))
  end

  # state.json "bag_use"
  def self.state
    guard { write_items } if !@written
    true
  end

  # Shared bits
  def self.item_id(name)
    if OLD
      id = DualScreenExport.const_id(PBItems, name)
      raise "Unknown item" if !id || id <= 0 || !$ItemData[id]
      raise "No #{PBItems.getName(id)} in your bag" if $PokemonBag.pbQuantity(id) <= 0
    else
      it = GameData::Item.try_get(name.to_s.to_sym)
      raise "Unknown item" if !it
      raise "No #{it.name} in your bag" if !$PokemonBag.pbHasItem?(it.id)
      id = it.id
    end
    id
  end

  def self.item_name(id); OLD ? PBItems.getName(id) : GameData::Item.get(id).name; end

  def self.party_index(party, pid)
    (0...party.length).find { |i| party[i] && party[i].personalID == pid.to_i }
  end

  # Battle
  # Takes the battle commands out of cmd.json; anything else keeps waiting there.
  def self.take_battle_command
    file = DualScreenCheats::CMD_FILE
    return nil if !File.exist?(file)
    text = File.open(file, "rb") { |f| f.read }
    return nil if !text.include?("battle_use")
    work = file + ".work"
    File.rename(file, work)
    text = File.open(work, "rb") { |f| f.read }
    (File.delete(work) rescue nil)
    text.force_encoding("UTF-8") if text.respond_to?(:force_encoding)
    data = DualScreenCheats.parse_json(text)
    cmds = (data.is_a?(Array) ? data : [data]).compact
    mine = cmds.select { |c| c.is_a?(Hash) && c["op"] == "battle_use" }
    rest = cmds - mine
    DualScreenExport.write_file(file, DualScreenExport.json(rest)) if !rest.empty? && !File.exist?(file)
    mine[-1]                              # tapped twice: only the last one
  end

  def self.result(cmd, ok, msg)
    DualScreenExport.write_file(DualScreenCheats::RESULT_FILE, DualScreenExport.json({
      "t" => Time.now.to_f, "results" => [{ "id" => cmd["id"], "ok" => ok, "msg" => msg }] }))
  end

  # The command menu is on screen. Leaves it with "Bag" when the app sent an item.
  def self.menu(scene)
    battle = scene.instance_variable_get(:@battle)
    return yield if battle.class.name =~ /Safari|BugContest/
    @pending = nil
    @menu = true
    ret = catch(:dualscreen_items) { yield }
    @menu = false
    return ret if ret != :bag
    guard { close_old_menu(scene) } if OLD
    1
  ensure
    @menu = false
  end

  def self.tick
    return if !@menu
    @frame += 1
    return if @frame % 6 != 0
    cmd = guard { take_battle_command }
    return if !cmd
    if cmd["t"] && (Time.now.to_f - cmd["t"].to_f) > MAX_AGE
      result(cmd, false, "Too late: that was sent earlier")
      return
    end
    begin
      id = item_id(cmd["item"])
      kind = info(id)["b"]
      raise "#{item_name(id)} can't be used in battle" if !kind
      raise "Choose a Pokemon first" if (kind == "mon" || kind == "move") && !cmd["pid"]
      cmd["id_num"] = id
      cmd["kind"] = kind
    rescue StandardError => e
      result(cmd, false, e.message.to_s)
      return
    end
    @pending = cmd
    @menu = false
    throw :dualscreen_items, :bag
  end

  # Uranium's own battle screen slides its buttons away after a choice
  def self.close_old_menu(scene)
    scene.instance_eval do
      if defined?(USENEWUI) && USENEWUI && @commandWindow
        10.times do
          @commandWindow.hide
          animateBattleSprites(true)
          pbGraphicsUpdate
        end
        @idleTimer = -1
        @vector.set(*VECTOR[0, 6])
        @vector.inc = 0.2
      end
    end
  end

  # Instead of the bag screen. v19: yields the choice, like the real one does.
  def self.choose_new(scene, idx_battler)
    cmd = @pending
    @pending = nil
    battle = scene.instance_variable_get(:@battle)
    id = cmd["id_num"]
    use = GameData::Item.get(id).battle_use
    move = -1
    case cmd["kind"]
    when "ball"
      target = cmd["target"]
      if !target || !battle.battlers[target] || battle.battlers[target].fainted?
        battle.eachOtherSideBattler(idx_battler) { |b| target = b.index }
      end
    when "mon", "move"
      party = battle.pbParty(idx_battler)
      target = party_index(party, cmd["pid"])
      return result(cmd, false, "That Pokemon is not in this battle") if !target
      if cmd["kind"] == "move"              # the move that needs it most
        moves = party[target].moves
        move = (0...moves.length).min_by { |i| moves[i].total_pp > 0 ? moves[i].pp / moves[i].total_pp.to_f : 2 } || -1
      end
    when "self"
      target = battle.battlers[idx_battler].pokemonIndex
    else
      target = idx_battler
    end
    ok = yield(id, use, target, move, Messages.new(battle))
    result(cmd, ok ? true : false, ok ? "Used #{item_name(id)}" : "#{item_name(id)} can't be used now")
  end

  # Uranium: returns [item, target] and takes the item out of the bag
  def self.choose_old(scene, idx_battler)
    cmd = @pending
    @pending = nil
    battle = scene.instance_variable_get(:@battle)
    id = cmd["id_num"]
    target = idx_battler
    if cmd["kind"] == "mon"
      target = party_index(battle.party1, cmd["pid"])
      if !target
        result(cmd, false, "That Pokemon is not in this battle")
        return [0, -1]
      end
    end
    pbConsumeItemInBattle($PokemonBag, id)
    result(cmd, true, "Used #{item_name(id)}")
    [id, target]
  end

  def self.pending?; @pending ? true : false; end

  # Overworld
  def self.busy?
    ($game_system.map_interpreter.running? rescue false) ||
      ($game_temp.message_window_showing rescue false) ||
      ($game_player.move_route_forcing rescue false) ? true : false
  end

  # bag commands open screens in the game: they wait until nothing else is going on
  def self.wait?
    file = DualScreenCheats::CMD_FILE
    return false if !File.exist?(file) || !busy?
    File.open(file, "rb") { |f| f.read }.include?("\"bag_")
  end

  def self.party_screen(idx, help)
    ret = nil
    pbFadeOutIn {
      scene = PokemonParty_Scene.new
      screen = PokemonPartyScreen.new(scene, $Trainer.party)
      screen.pbStartScene(help, false)
      (scene.pbSelect(idx) rescue nil)
      begin
        ret = yield screen
      ensure
        screen.pbEndScene
      end
    }
    ret
  end

  def self.command(cmd)
    raise "The battle is over" if cmd["op"] == "battle_use"
    idx = nil
    if cmd["pid"]
      idx = party_index($Trainer.party, cmd["pid"])
      raise "That Pokemon is not in your party" if !idx
    end
    return take(idx) if cmd["op"] == "bag_take"
    id = item_id(cmd["item"])
    cmd["op"] == "bag_give" ? give(id, idx) : use(id, idx)
  end

  def self.use(id, idx)
    name = item_name(id)
    if OLD || !idx
      ret = pbUseItem($PokemonBag, id).to_i
      OLD ? Kernel.pbUseKeyItemInField(id) : pbUseKeyItemInField(id) if ret == 2
      return ret > 0 ? "Used #{name}" : "Closed the #{name}"
    end
    pk = $Trainer.party[idx]
    raise "Items can't be used on an Egg" if pk.egg?
    ok = party_screen(idx, _INTL("Use on which Pokemon?")) { |s| pbUseItemOnPokemon(id, pk, s) }
    ok ? "Used #{name} on #{pk.name}" : "#{name} had no effect on #{pk.name}"
  end

  def self.give(id, idx)
    name = item_name(id)
    raise "The #{name} can't be held" if !info(id)["h"]
    if OLD
      ok = false
      pbFadeOutIn(99999) {
        ok = PokemonScreen.new(PokemonScreen_Scene.new, $Trainer.party).pbPokemonGiveScreen(id)
      }
    else
      raise "Choose a Pokemon first" if !idx
      pk = $Trainer.party[idx]
      raise "Eggs can't hold items" if pk.egg?
      ok = party_screen(idx, _INTL("Give to which Pokemon?")) { |s| pbGiveItemToPokemon(id, pk, s, idx) }
    end
    ok ? "Gave the #{name}" : "Nothing changed"
  end

  def self.take(idx)
    raise "Take it in the game's party screen" if OLD
    raise "Choose a Pokemon first" if !idx
    pk = $Trainer.party[idx]
    raise "#{pk.name} isn't holding anything" if !pk.hasItem?
    ok = party_screen(idx, _INTL("Take the held item?")) { |s| pbTakeItemFromPokemon(pk, s) }
    ok ? "Took the item from #{pk.name}" : "Nothing changed"
  end
end

# Hooks
DualScreenHooks.register("PokeBattle_Scene", :pbCommandMenuEx) do |scene, orig, args, blk|
  DualScreenItems.menu(scene) { scene.send(orig, *args, &blk) }
end

DualScreenHooks.register("PokeBattle_Scene", :pbInputUpdate) do |scene, orig, args, blk|
  ret = scene.send(orig, *args, &blk)
  DualScreenItems.tick
  ret
end

DualScreenHooks.register("PokeBattle_Scene", :pbItemMenu) do |scene, orig, args, blk|
  if !DualScreenItems.pending?
    scene.send(orig, *args, &blk)
  elsif DualScreenItems::OLD
    DualScreenItems.choose_old(scene, args[0])
  else
    DualScreenItems.choose_new(scene, args[0]) { |*choice| blk.call(*choice) }
  end
end

class << DualScreenCheats
  unless method_defined?(:__dsitems_process)
    alias __dsitems_process process_commands
    def process_commands(*args)
      DualScreenItems.wait? ? false : __dsitems_process(*args)
    end
  end
end
