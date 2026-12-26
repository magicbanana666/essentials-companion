# Uranium's version of game/shared/DualScreenField.rb: wild pin, PC anywhere, using items,
# trade evolutions without a partner, hatching, wild alerts, level cap and game speed.
# field.json holds the settings and the last wild alert.
#
# Loads after DualScreenCompanion.rb. Same rules as that file (Ruby 1.8, ASCII).
module DualScreenCheats
  FIELD_FILE = DualScreenExport::DIR + "/field.json"
  # these open a screen or message, so they wait until no event runs
  UI_OPS = ["pc_open", "pc_items", "relearn", "teach_tm", "use_item", "give_item", "take_item",
            "trade_evolve", "hatch", "nickname", "use_evo_item"]
  TIME_SUFFIXES = ["Morning", "Day", "Night"]
  MAX_SPEED = 5

  # "give everything" buttons: group => pocket number
  GIVE_POCKETS = { "medicine" => 2, "balls" => 3, "tms" => 4, "berries" => 5, "battle" => 7 }
  # both teach Cut and no event gives them. The other HMs are fine: using them on the map
  # still needs the badge.
  SKIP_ITEMS = /\AHM0[15]\z/
  # Key items that do something and that no story event waits for. The Surfboard and the
  # items like it are left out: those come from the story.
  USEFUL_KEY_ITEMS = ["BICYCLE", "OLDROD", "GOODROD", "SUPERROD", "TOWNMAP", "COINCASE", "POKERADAR",
                      "EXPSHAREALL", "OVALCHARM", "SHINYCHARM", "SPRINKLOTAD"]

  @pin = nil          # { "sp", "method", "min", "max", "map" } (session only)
  @level_cap = nil    # Integer or nil (kept in field.json)
  @alert_on = true
  @alert = nil        # last wild alert { "t", "msg", "kind" }
  @enc_off = false    # no wild encounters while walking (kept in field.json)
  @catch_all = false  # every ball catches (kept in field.json)
  @capping = false    # true while pbGainEXP runs with a level cap
  @field_loaded = false
  @field_written = false
  @skip = 0

  def self.pin; @pin; end
  def self.level_cap; @level_cap; end
  def self.alert_on; @alert_on; end
  def self.enc_off; @enc_off; end
  def self.catch_all; @catch_all; end

  def self.load_field
    @field_loaded = true
    return if !File.exist?(FIELD_FILE)
    d = parse_json(File.open(FIELD_FILE, "rb") { |f| f.read })
    return if !d.is_a?(Hash)
    @level_cap = d["cap"].to_i > 0 ? d["cap"].to_i : nil
    @alert_on = d["alert_on"] != false
    @enc_off = d["enc_off"] == true
    @catch_all = d["catch_all"] == true
  rescue
  end

  def self.write_field
    @field_written = true
    DualScreenExport.write_file(FIELD_FILE, DualScreenExport.json({
      "t" => Time.now.to_f, "pin" => @pin, "cap" => @level_cap, "alert_on" => @alert_on, "alert" => @alert,
      "enc_off" => @enc_off, "catch_all" => @catch_all,
      "groups" => ["medicine", "balls", "tms", "berries", "battle", "key"], "clean_tms" => false }))
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end

  # every 20 frames on the overworld, also drops the pin after a map change
  def self.field_tick
    load_field if !@field_loaded
    if @pin && $game_map && $game_map.map_id != @pin["map"]
      @pin = nil
      write_field
    end
    write_field if !@field_written
  end

  # LandDay -> Land
  def self.enc_base(t)
    t = t.to_s
    TIME_SUFFIXES.each { |s| return t[0, t.length - s.length] if t.length > s.length && t[-s.length, s.length] == s }
    t
  end

  # the next encounters with that method on this map become the pinned species
  def self.apply_pin(enctype, ret)
    pin = @pin
    return ret if !pin || !ret
    return ret if !$game_map || $game_map.map_id != pin["map"]   # field_tick clears it
    return ret if enc_base(EncounterTypes::Names[enctype]) != enc_base(pin["method"])
    sp = DualScreenExport.const_id(PBSpecies, pin["sp"])
    return ret if sp <= 0
    lo = pin["min"]; hi = pin["max"]
    [sp, lo + rand(hi - lo + 1)]
  rescue
    ret
  end

  def self.item_use_info(it)
    h = { "fu" => $ItemData[it][ITEMUSE].to_i, "hold" => !pbIsImportantItem?(it) }
    h["out"] = true if (ItemHandlers.hasOutHandler(it) rescue false)
    h["useon"] = true if (ItemHandlers.hasUseOnPokemonHandler(it) rescue false) || pbIsMachine?(it)
    h["move"] = DualScreenExport.mid($ItemData[it][ITEMMACHINE]) if pbIsMachine?(it) && $ItemData[it][ITEMMACHINE].to_i > 0
    h
  end

  # TMs from the bag it can still learn
  def self.field_fields(pkmn)
    return {} if !pkmn || pkmn.egg?
    can = tm_moves(pkmn.species)
    ok = bag_machines.select { |m| can.include?(m[1]) && !pkmn.knowsMove?(m[1]) }
    { "tm_ok" => ok.map { |m| DualScreenExport.iid(m[0]) }, "relearn" => (pbHasRelearnableMove?(pkmn) ? true : false) }
  rescue
    {}
  end

  def self.bag_machines
    ret = []
    ($PokemonBag.pockets[4] || []).each do |slot|
      it = slot[0]
      ret.push([it, $ItemData[it][ITEMMACHINE]]) if it && it > 0 && pbIsMachine?(it) && $ItemData[it][ITEMMACHINE].to_i > 0
    end
    ret
  rescue
    []
  end

  def self.find_pokemon(pid)
    ($Trainer.party || []).each { |p| return p if p && p.personalID == pid }
    st = $PokemonStorage
    if st
      (0...st.maxBoxes).each do |b|
        (0...st.maxPokemon(b)).each do |i|
          p = st[b, i]
          return p if p && p.personalID == pid
        end
      end
    end
    nil
  end

  # [pokemon, slot]
  def self.party_mon(pid)
    ($Trainer.party || []).each_with_index { |p, i| return [p, i] if p && p.personalID == pid.to_i }
    raise "Only for Pokemon in your party"
  end

  def self.need_item(id)
    item = DualScreenExport.const_id(PBItems, id)
    raise "Unknown item" if item <= 0 || !$ItemData[item]
    raise "No " + DualScreenExport.item_name(item) + " in your bag" if $PokemonBag.pbQuantity(item) <= 0
    item
  end

  # One command for a whole group. TMs and key items: one of each you don't have yet.
  # The rest: qty more of each, up to a full slot.
  def self.give_group(group, qty)
    pocket = GIVE_POCKETS[group]
    raise "Unknown group" if !pocket && group != "key"
    single = !pocket || group == "tms"
    qty = single ? 1 : clamp(qty, 1, BAGMAXPERSLOT)
    n = 0
    for it in 1..PBItems.maxValue
      id = cmap(PBItems)[it]
      next if !id || !$ItemData[it] || DualScreenExport.item_name(it).to_s.empty?
      if pocket
        next if pbGetPocket(it) != pocket || id =~ SKIP_ITEMS
      else
        next if !USEFUL_KEY_ITEMS.include?(id)
      end
      have = $PokemonBag.pbQuantity(it)
      add = single ? (have > 0 ? 0 : 1) : [qty, BAGMAXPERSLOT - have].min
      next if add <= 0
      n += 1 if $PokemonBag.pbStoreItem(it, add)
    end
    return (single ? "You already have all of them" : "Everything is already at the maximum") if n == 0
    single ? "Added " + n.to_s + " new items" : "Added " + qty.to_s + "x of " + n.to_s + " items"
  end

  # Uses the game's own item code in the real party screen, so it looks the same as
  # using the item from the bag.
  def self.with_party_screen(idx, help)
    ret = nil
    pbFadeOutIn(99999) {
      scene = PokemonScreen_Scene.new
      screen = PokemonScreen.new(scene, $Trainer.party)
      screen.pbStartScene(help, false)
      (scene.pbSelect(idx) rescue nil)
      begin
        ret = yield(screen)
      ensure
        screen.pbEndScene
      end
    }
    ret
  end

  # stands in for the party screen when an item is used on a Pokemon in a box
  class ItemScene
    def pbDisplay(text); Kernel.pbMessage(text); end
    def pbConfirm(text); Kernel.pbConfirmMessage(text); end
    def pbRefresh(*args); end
    def pbHardRefresh(*args); end
    def pbRefreshSingle(*args); end
    def pbRefreshAnnotations(*args); end
  end

  # like pbUseItem does after picking a Pokemon
  def self.use_on(item, pk, screen)
    ok = ItemHandlers.triggerUseOnPokemon(item, pk, screen)
    $PokemonBag.pbDeleteItem(item) if ok && $ItemData[item][ITEMUSE] == 1
    ok
  end

  # New species or 0. pbTradeCheckEvolution eats the item before the evolution has started,
  # so check it here. Trade for a certain species: just pretend the partner is there.
  # Returns [species, used item]
  def self.trade_evolution(pk)
    return [0, 0] if isConst?(pk.item, PBItems, :EVERSTONE)
    pbGetEvolvedFormData(pk.species).each do |evo|
      name = PBEvolution::EVONAMES[evo[0]]
      return [evo[2], 0] if name == "Trade" || name == "TradeSpecies"
      return [evo[2], evo[1]] if name == "TradeItem" && pk.item == evo[1]
    end
    [0, 0]
  end

  # nil = not one of ours
  def self.field_run(op, cmd)
    x = DualScreenExport
    case op
    when "wild_pin"
      if cmd["species"].to_s.empty?
        @pin = nil
        write_field
        return "Wild pin removed"
      end
      sp = species_id(cmd["species"])
      lo = clamp(cmd["min"], 1, PBExperience::MAXLEVEL)
      hi = clamp(cmd["max"], lo, PBExperience::MAXLEVEL)
      @pin = { "sp" => x.sid(sp), "method" => cmd["method"].to_s, "min" => lo, "max" => hi,
               "map" => $game_map.map_id, "name" => x.species_name(sp) }
      write_field
      "Pinned: " + x.species_name(sp) + " (Lv " + (lo == hi ? lo.to_s : lo.to_s + "-" + hi.to_s) + ") on this map"
    when "pc_open"
      raise "No PC storage" if !$PokemonStorage
      pbFadeOutIn(99999) {
        scene = PokemonStorageScene.new
        screen = PokemonStorageScreen.new(scene, $PokemonStorage)
        screen.pbStartScreen(2)
      }
      "Closed the Pokemon storage"
    when "pc_items"
      begin
        pbPCItemStorage
      ensure
        # its menu can leave this on, and then the player can't move any more
        $game_temp.message_window_showing = false
      end
      "Closed the item storage"
    when "relearn"
      pk = party_mon(cmd["pid"])[0]
      raise "Eggs can't learn moves" if pk.egg?
      raise pk.name + " has no moves to relearn" if !pbHasRelearnableMove?(pk)
      pbRelearnMoveScreen(pk) ? pk.name + " learned a move" : pk.name + " didn't learn a move"
    when "forget_move"
      pk = party_mon(cmd["pid"])[0]
      idx = cmd["index"].to_i
      raise pk.name + " must keep at least one move" if pk.numMoves <= 1
      m = (idx >= 0 && idx < 4) ? pk.moves[idx] : nil
      raise "No move in that slot" if !m || m.id <= 0
      name = x.move_name(m.id)
      pk.pbDeleteMoveAtIndex(idx)
      pk.name + " forgot " + name
    when "nickname"
      pk = party_mon(cmd["pid"])[0]
      raise "Eggs can't be nicknamed" if pk.egg?
      if cmd["ingame"]
        name = pbEnterPokemonName(_INTL("{1}'s nickname?", x.species_name(pk.species)), 0, MAXPOKENAMELENGTH, "", pk)
      else
        # count characters, not bytes
        name = (cmd["name"].to_s.strip.unpack("U*")[0, MAXPOKENAMELENGTH].pack("U*") rescue "")
      end
      pk.name = name.to_s.empty? ? x.species_name(pk.species) : name
      "Nickname: " + pk.name
    when "teach_tm"
      pk, idx = party_mon(cmd["pid"])
      item = need_item(cmd["item"])
      raise x.item_name(item) + " is not a TM/HM" if !pbIsMachine?(item) || $ItemData[item][ITEMMACHINE].to_i <= 0
      move = $ItemData[item][ITEMMACHINE]
      mname = x.move_name(move)
      raise "Eggs can't learn moves" if pk.egg?
      raise pk.name + " already knows " + mname if pk.knowsMove?(move)
      raise pk.name + " can't learn " + mname if !pbSpeciesCompatible?(pk.species, move)
      ok = with_party_screen(idx, _INTL("Teach {1}?", mname)) { |s| pbLearnMove(pk, move, false, true) }
      $PokemonBag.pbDeleteItem(item) if ok && pbIsTechnicalMachine?(item) && !INFINITETMS
      ok ? pk.name + " learned " + mname : pk.name + " did not learn " + mname
    when "use_item"
      item = need_item(cmd["item"])
      name = x.item_name(item)
      if cmd["pid"].nil?
        ret = pbUseItem($PokemonBag, item)
        Kernel.pbUseKeyItemInField(item) if ret == 2
        return ret.to_i > 0 ? "Used " + name : name + " was not used"
      end
      pk, idx = party_mon(cmd["pid"])
      raise name + " can't be used on a Pokemon" if !ItemHandlers.hasUseOnPokemonHandler(item)
      raise "Items can't be used on an Egg" if pk.egg?
      before = pk.species
      ok = with_party_screen(idx, _INTL("Use on which Pok\303\251mon?")) { |s| use_on(item, pk, s) }
      return name + " had no effect on " + pk.name if !ok
      "Used " + name + " on " + pk.name + (pk.species != before ? " - it evolved into " + x.species_name(pk.species) + "!" : "")
    when "use_evo_item"
      item = need_item(cmd["item"])
      name = x.item_name(item)
      pk = find_pokemon(cmd["pid"].to_i)
      raise "Pokemon not found" if !pk
      raise "Eggs can't evolve" if pk.egg?
      if !ItemHandlers.hasUseOnPokemonHandler(item) || pbCheckEvolution(pk, item) <= 0
        raise pk.name + " can't evolve with " + name + " right now"
      end
      before = pk.species
      use_on(item, pk, ItemScene.new)
      pk.species != before ? "Evolved into " + x.species_name(pk.species) + "!" : pk.name + " did not evolve"
    when "give_item"
      pk, idx = party_mon(cmd["pid"])
      item = need_item(cmd["item"])
      raise "The " + x.item_name(item) + " can't be held" if pbIsImportantItem?(item)
      raise "Eggs can't hold items" if pk.egg?
      ok = with_party_screen(idx, _INTL("Give to which Pok\303\251mon?")) { |s| s.pbGiveMail(item, pk, idx) }
      ok ? pk.name + " is holding the " + x.item_name(item) : "Nothing changed"
    when "take_item"
      pk, idx = party_mon(cmd["pid"])
      raise pk.name + " isn't holding anything" if pk.item.to_i <= 0
      name = x.item_name(pk.item)
      with_party_screen(idx, _INTL("Take the held item?")) { |s| s.pbTakeMail(pk) }
      pk.item.to_i <= 0 ? "Took the " + name + " from " + pk.name : "Nothing changed"
    when "trade_evolve"
      pk = find_pokemon(cmd["pid"].to_i)
      raise "Pokemon not found" if !pk
      raise "Eggs can't evolve" if pk.egg?
      newsp, used = trade_evolution(pk)
      raise pk.name + " can't evolve by trade right now" if newsp <= 0
      before = pk.species
      pbFadeOutInWithMusic(99999) {
        evo = PokemonEvolutionScene.new
        evo.pbStartScreen(pk, newsp)
        evo.pbEvolution(false)
        evo.pbEndScreen
      }
      return pk.name + " did not evolve" if pk.species == before
      pk.item = 0 if used > 0 && pk.item == used
      x.species_name(before) + " evolved into " + x.species_name(pk.species) + "!"
    when "hatch"
      pk = party_mon(cmd["pid"])[0]
      raise "That is not an Egg" if !pk.egg?
      pk.eggsteps = 0
      pbHatch(pk)
      x.species_name(pk.species) + " hatched!"
    when "level_cap"
      n = cmd["cap"].to_i
      @level_cap = n > 0 ? [n, PBExperience::MAXLEVEL].min : nil
      write_field
      @level_cap ? "Level cap: Lv " + @level_cap.to_s : "Level cap off"
    when "encounters"
      @enc_off = cmd["on"] ? false : true
      write_field
      @enc_off ? "Wild encounters off" : "Wild encounters on"
    when "give_group"
      give_group(cmd["group"].to_s, cmd["qty"])
    when "catch_all"
      @catch_all = cmd["on"] ? true : false
      write_field
      @catch_all ? "Every ball catches now" : "Normal catch chances"
    when "field_alert"
      @alert_on = cmd["on"] ? true : false
      write_field
      @alert_on ? "Wild alert banner on" : "Wild alert banner off"
    when "speed"
      $GameSpeed = clamp(cmd["value"], 1, MAX_SPEED)
      @skip = 0
      "Game speed " + $GameSpeed.to_s + "x"
    else
      nil
    end
  end

  # Game speed: draw one frame out of $GameSpeed. The game waits in Graphics.update, so
  # everything else runs that much faster. Not on the title or online screens.
  def self.skip_frame?
    n = $GameSpeed
    return false if !n || n <= 1 || !$scene.is_a?(Scene_Map)
    @skip += 1
    return true if @skip < n
    @skip = 0
    false
  end

  # Around pbGainEXP. That one does the whole party at once, but all EXP goes through
  # PBExperience.pbAddExperience. Nobody gets past the cap; at the cap there's no message
  # and no EVs either.
  def self.with_cap(battle)
    was = @capping
    @capping = !@level_cap.nil? && DualScreenExport::BATTLE_CLASSES.include?(battle.class.name)
    yield
  ensure
    @capping = was
  end

  def self.cap_exp(before, after, growth)
    return after if !@capping || !@level_cap || !after.is_a?(Integer) || @level_cap >= PBExperience::MAXLEVEL
    limit = PBExperience.pbGetStartExperience(@level_cap, growth)
    [after, [limit, before].max].min
  rescue
    after
  end

  # banner at the start of a wild battle, no message box
  def self.wild_alert(battle)
    return if !@alert_on || battle.opponent
    return if !DualScreenExport::BATTLE_CLASSES.include?(battle.class.name)
    foes = (battle.party2 || []).compact
    shiny = foes.find { |p| p.isShiny? }
    fresh = foes.find { |p| !$Trainer.owned[p.species] }
    pk = shiny || fresh
    return if !pk
    name = DualScreenExport.species_name(pk.species)
    if shiny
      msg = "Shiny " + name + "!" + ($Trainer.owned[pk.species] ? "" : " (not caught yet)")
    else
      msg = "New! " + name + " - not caught yet"
    end
    @alert = { "t" => Time.now.to_f, "msg" => msg, "kind" => (shiny ? "shiny" : "new"),
               "icon" => DualScreenExport.mon_icon(pk) }
    DualScreenBanner.show(msg, shiny ? :shiny : :new)
    write_field
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    DualScreenExport.log_error(e)
  end
end

# banner at the top of the screen, about 3 seconds
module DualScreenBanner
  H = 34
  DURATION = 3.0
  @sprite = nil

  def self.show(text, kind = :new)
    hide
    w = Graphics.width
    @vp = Viewport.new(0, 0, w, H)
    @vp.z = 999999
    bmp = Bitmap.new(w, H)
    bmp.fill_rect(0, 0, w, H, kind == :shiny ? Color.new(150, 100, 0, 220) : Color.new(20, 70, 120, 220))
    bmp.fill_rect(0, H - 3, w, 3, kind == :shiny ? Color.new(255, 214, 64) : Color.new(120, 200, 255))
    (pbSetSystemFont(bmp) rescue nil)
    bmp.font.color = Color.new(255, 255, 255)
    bmp.draw_text(0, 2, w, H - 5, text, 1)
    @sprite = Sprite.new(@vp)
    @sprite.bitmap = bmp
    @sprite.y = -H
    @t0 = Time.now.to_f
  rescue Exception => e
    raise e if DualScreenExport.fatal?(e)
    hide
    DualScreenExport.log_error(e)
  end

  def self.update
    return if !@sprite
    el = Time.now.to_f - @t0
    return hide if el >= DURATION || el < 0
    @sprite.y = el < 0.25 ? (-H + H * el / 0.25).round : 0
    @sprite.opacity = el > DURATION - 0.5 ? (255 * (DURATION - el) / 0.5).round : 255
  rescue
    hide
  end

  def self.hide
    (@sprite.bitmap.dispose rescue nil) if @sprite
    (@sprite.dispose rescue nil) if @sprite
    (@vp.dispose rescue nil) if @vp
    @sprite = nil; @vp = nil
    nil
  end

  def self.visible?; !@sprite.nil?; end
end

DualScreenHooks.register("PokeBattle_Battle", :pbStartBattle) do |battle, orig, args, blk|
  DualScreenCheats.wild_alert(battle)
  battle.send(orig, *args, &blk)
end

DualScreenHooks.register("PokeBattle_Battle", :pbGainEXP) do |battle, orig, args, blk|
  DualScreenCheats.with_cap(battle) { battle.send(orig, *args, &blk) }
end

module PBExperience
  class << self
    if method_defined?(:pbAddExperience) && !method_defined?(:__dsfield_pbAddExperience)
      alias __dsfield_pbAddExperience pbAddExperience
      def pbAddExperience(currexp, expgain, growth)
        DualScreenCheats.cap_exp(currexp, __dsfield_pbAddExperience(currexp, expgain, growth), growth)
      end
    end
  end
end

# trainers' Pokemon are safe, the game blocks the ball before this
module BallHandlers
  class << self
    if method_defined?(:isUnconditional?) && !method_defined?(:__dsfield_isUnconditional?)
      alias __dsfield_isUnconditional? isUnconditional?
      def isUnconditional?(ball, battle, battler)
        return true if DualScreenCheats.catch_all && DualScreenExport::BATTLE_CLASSES.include?(battle.class.name)
        __dsfield_isUnconditional?(ball, battle, battler)
      end
    end
  end
end

class Object
  # Functions outside a class are public or private, depending on how the scripts get loaded.
  # Uranium calls some of them as Kernel.xxx, so leave ours public.
  def self.__dsfield_wrap?(m)
    return false if method_defined?("__dsfield_#{m}") || private_method_defined?("__dsfield_#{m}")
    method_defined?(m) || private_method_defined?(m)
  end

  # Only stops encounters from walking and surfing. Fishing, Rock Smash, Headbutt and
  # story battles don't pass through here.
  if __dsfield_wrap?("pbBattleOnStepTaken")
    alias __dsfield_pbBattleOnStepTaken pbBattleOnStepTaken
    def pbBattleOnStepTaken(*args)
      return if DualScreenCheats.enc_off
      __dsfield_pbBattleOnStepTaken(*args)
    end
  end

  # back to normal speed as soon as the game goes online
  if __dsfield_wrap?("pbDownloadData")
    alias __dsfield_pbDownloadData pbDownloadData
    def pbDownloadData(*args, &blk)
      $GameSpeed = 1
      __dsfield_pbDownloadData(*args, &blk)
    end
  end

  if __dsfield_wrap?("pbPostData")
    alias __dsfield_pbPostData pbPostData
    def pbPostData(*args, &blk)
      $GameSpeed = 1
      __dsfield_pbPostData(*args, &blk)
    end
  end
end
