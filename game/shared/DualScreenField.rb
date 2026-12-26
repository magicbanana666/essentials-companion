# Everything the app can do in the field: wild pin, PC anywhere, Pokémon Center stuff,
# items, trade evolutions without a partner, hatching, wild alerts and the level cap.
# field.json holds the settings and the last wild alert.
#
# Same file for Fire Ash and Infinite Fusion (Kanto + Hoenn). Load it after the companion
# plugin of the game (Fire Ash: after DualScreenCheats).
module DualScreenCheats
  FIELD_FILE = DualScreenExport::DIR + "/field.json"
  # these open a screen or message, so they wait until no event runs
  UI_OPS = ["pc_open", "pc_items", "relearn", "teach_tm", "use_item", "give_item", "take_item",
            "trade_evolve", "hatch", "nickname"]
  FUSION = (DualScreenExport::GAME_ID rescue "fireash") == "infinitefusion"
  # IF Hoenn has tables per kind of weather too (LandRain)
  TIME_SUFFIXES = ["Day", "Night", "Morning", "Afternoon", "Evening"] + (FUSION ? ["Sunny", "Rain", "Wind", "Storm", "Fog"] : [])

  # "give everything" buttons: group => pocket number
  GIVE_POCKETS = { "medicine" => 2, "balls" => 3, "tms" => 4, "berries" => 5, "battle" => 7 }
  # Fire Ash only uses TM01-TM135. The HMs, the TRs and TM00 are leftovers in the item list:
  # no event or shop has them.
  UNUSED_MACHINES = /\A(?:HM\d+|TR\d+|TM00)\z/
  # not for the player: the "All ..." buttons skip these
  SKIP_ITEMS = FUSION ? /\A(?:TM00|DEBUG\w*|UNKNOWN|ODDKEYSTONE_FULL)\z/ : UNUSED_MACHINES
  # Key items that are handy and that no story event waits for. Tickets, passes, the
  # Silph Scope, Secret Potion, GS Ball... are left out on purpose.
  USEFUL_KEY_ITEMS = FUSION ?
   [:BICYCLE, :OLDROD, :GOODROD, :SUPERROD, :ITEMFINDER, :DOWSINGMACHINE, :POKERADAR, :TOWNMAP,
    :SPRAYDUCK, :WAILMERPAIL, :OVALCHARM, :SHINYCHARM, :EXPALL, :BOXLINK, :SLEEPINGBAG,
    :INFINITESPLICERS, :INFINITEREVERSERS] :
   [:BICYCLE, :OLDROD, :GOODROD, :SUPERROD, :ITEMFINDER, :DOWSINGMACHINE, :POKERADAR,
    :TOWNMAP, :INFINITEROPE, :POKEMONBOXLINK, :SPRAYDUCK, :SPRINKLOTAD, :WAILMERPAIL,
    :OVALCHARM, :SHINYCHARM, :EXPCHARM, :CATCHINGCHARM, :MEGARING, :ZRING, :ZPOWERRING, :DYNAMAXBAND,
    :GRACIDEA, :DNASPLICERS, :REVEALGLASS, :PRISONBOTTLE, :NSOLARIZER, :NLUNARIZER, :REINSOFUNITY,
    :ROTOMCATALOG, :ZYGARDECUBE]

  @pin = nil          # { "sp", "method", "min", "max", "map" } (session only)
  @level_cap = nil    # Integer or nil (kept in field.json)
  @alert_on = true
  @alert = nil        # last wild alert { "t", "msg", "kind" }
  @enc_off = false    # no wild encounters while walking (kept in field.json)
  @catch_all = false  # every ball catches (kept in field.json)
  @exp_limit = nil    # set while pbGainExpOne runs with a level cap
  @field_loaded = false
  @field_written = false

  class << self
    attr_accessor :exp_limit
    attr_reader :pin, :level_cap, :alert_on, :enc_off, :catch_all
  end

  module_function

  def load_field
    @field_loaded = true
    return if !File.exist?(FIELD_FILE)
    d = parse_json(File.open(FIELD_FILE, "rb") { |f| f.read }.force_encoding("UTF-8")) rescue nil
    return if !d.is_a?(Hash)
    @level_cap = d["cap"].to_i > 0 ? d["cap"].to_i : nil
    @alert_on = d["alert_on"] != false
    @enc_off = d["enc_off"] == true
    @catch_all = d["catch_all"] == true
  rescue
  end

  def write_field
    @field_written = true
    DualScreenExport.write_file(FIELD_FILE, DualScreenExport.json({
      "t" => Time.now.to_f, "pin" => @pin, "cap" => @level_cap, "alert_on" => @alert_on, "alert" => @alert,
      "enc_off" => @enc_off, "catch_all" => @catch_all,
      "groups" => GIVE_POCKETS.keys + ["key"], "clean_tms" => !FUSION }))
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end

  # every 20 frames on the overworld, also drops the pin after a map change
  def field_tick
    load_field if !@field_loaded
    if @pin && $game_map && $game_map.map_id != @pin["map"]
      @pin = nil
      write_field
    end
    write_field if !@field_written
  end

  # the next encounters with that method on this map become the pinned species
  def enc_base(t)
    t = t.to_s
    TIME_SUFFIXES.each { |s| return t[0, t.length - s.length] if t.length > s.length && t.end_with?(s) }
    t
  end

  def apply_pin(enc_type, ret)
    pin = @pin
    return ret if !pin || !ret
    return ret if !$game_map || $game_map.map_id != pin["map"]   # field_tick clears it
    return ret if enc_type && enc_base(enc_type) != enc_base(pin["method"])
    lo = pin["min"].to_i; hi = [pin["max"].to_i, lo].max
    lv = lo > 0 ? lo + rand(hi - lo + 1) : ret[1]
    [pin["sp"].to_sym, lv]
  rescue
    ret
  end

  def item_use_info(it)
    h = { "fu" => (it.field_use rescue 0), "hold" => (it.can_hold? rescue false) }
    h["out"] = true if (ItemHandlers.hasOutHandler(it.id) rescue false)
    h["useon"] = true if (ItemHandlers.hasUseOnPokemon(it.id) rescue false) || (it.is_machine? rescue false)
    h["move"] = it.move.to_s if (it.is_machine? rescue false) && it.move
    h
  end

  # TMs from the bag it can still learn
  def field_fields(pkmn)
    return {} if !pkmn || (pkmn.egg? rescue true)
    ok = []
    bag_machines.each do |item, move|
      ok.push(item.to_s) if !pkmn.hasMove?(move) && (pkmn.compatible_with_move?(move) rescue false)
    end
    { "tm_ok" => ok, "relearn" => (pkmn.can_relearn_move? rescue false) }
  rescue
    {}
  end

  def bag_machines
    ret = []
    ($PokemonBag.pockets || []).each do |pocket|
      (pocket || []).each do |slot|
        d = GameData::Item.try_get(slot[0]) rescue nil
        ret.push([d.id, d.move]) if d && (d.is_machine? rescue false) && d.move
      end
    end
    ret
  rescue
    []
  end

  # IF: exists? is true for everything and fusions have no icon file
  def known_species?(sp)
    FUSION ? valid_species?(sp) : GameData::Species.exists?(sp)
  end

  def mon_picture(pk)
    DualScreenExport.respond_to?(:pokemon_icon) ? DualScreenExport.pokemon_icon(pk) : GameData::Species.icon_filename_from_pokemon(pk)
  rescue
    nil
  end

  def party_mon(pid)
    i = ($Trainer.party || []).index { |p| p && p.personalID == pid.to_i }
    raise "Only for Pokémon in your party" if !i
    [$Trainer.party[i], i]
  end

  # One command for a whole group. TMs and key items: one of each you don't have yet.
  # The rest: qty more of each, up to a full slot.
  def give_group(group, qty)
    pocket = GIVE_POCKETS[group]
    raise "Unknown group" if !pocket && group != "key"
    single = !pocket || group == "tms"
    max = (Settings::BAG_MAX_PER_SLOT rescue 999)
    qty = single ? 1 : [[qty.to_i, 1].max, max].min
    n = 0
    GameData::Item.each do |it|
      if pocket
        next if it.pocket != pocket
        next if it.id.to_s =~ SKIP_ITEMS
      else
        next if !USEFUL_KEY_ITEMS.include?(it.id) && it.id.to_s !~ /IUMZ\z/
        # IF: switched off or upgraded it's another item
        next if FUSION && ((it.id == :EXPALL && $PokemonBag.pbQuantity(:EXPALLOFF) > 0) ||
                           (it.id == :INFINITESPLICERS && $PokemonBag.pbQuantity(:INFINITESPLICERS2) > 0))
      end
      have = $PokemonBag.pbQuantity(it.id)
      add = single ? (have > 0 ? 0 : 1) : [qty, max - have].min
      next if add <= 0
      n += 1 if $PokemonBag.pbStoreItem(it.id, add)
    end
    return (single ? "You already have all of them" : "Everything is already at the maximum") if n == 0
    single ? "Added #{n} new items" : "Added #{qty}x of #{n} items"
  end

  # takes the unused machines out of the bag again
  def remove_unused_machines
    n = 0
    GameData::Item.each do |it|
      next if it.id.to_s !~ UNUSED_MACHINES
      have = $PokemonBag.pbQuantity(it.id)
      n += 1 if have > 0 && $PokemonBag.pbDeleteItem(it.id, have)
    end
    n == 0 ? "No HMs or TRs in your bag" : "Removed #{n} HMs/TRs that Fire Ash doesn't use"
  end

  def need_item(id)
    item = sym(id)
    raise "Unknown item" if !item || !GameData::Item.exists?(item)
    raise "No #{GameData::Item.get(item).name} in your bag" if !$PokemonBag.pbHasItem?(item)
    GameData::Item.get(item)
  end

  # Uses the game's own item code in the real party screen, so it looks the same as
  # using the item from the bag.
  def with_party_screen(idx, help)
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

  def evolve_scene(pk, newspecies)
    pbFadeOutInWithMusic {
      evo = PokemonEvolutionScene.new
      evo.pbStartScreen(pk, newspecies)
      evo.pbEvolution(false)
      evo.pbEndScreen
    }
  end

  # nil = not one of ours
  def field_run(op, cmd)
    case op
    when "wild_pin"
      sp = cmd["species"]
      if sp.nil? || sp.to_s.empty?
        @pin = nil
        write_field
        return "Wild pin removed"
      end
      raise "Unknown species" if !known_species?(sp.to_sym)
      data = GameData::Species.get(sp.to_sym)
      lo = [cmd["min"].to_i, 1].max
      hi = [cmd["max"].to_i, lo].max
      @pin = { "sp" => data.id.to_s, "method" => cmd["method"].to_s, "min" => lo, "max" => hi,
               "map" => $game_map.map_id, "name" => data.name }
      write_field
      "Pinned: #{data.name} (Lv #{lo == hi ? lo : "#{lo}–#{hi}"}) on this map"
    when "pc_open"
      raise "No PC storage" if !$PokemonStorage
      pbFadeOutIn {
        scene = PokemonStorageScene.new
        screen = PokemonStorageScreen.new(scene, $PokemonStorage)
        screen.pbStartScreen(0)
      }
      "Closed the Pokémon storage"
    when "pc_items"
      begin
        pbPCItemStorage
      ensure
        # its menu leaves this on (a real PC shows a message afterwards, which clears it)
        # and then the player can't move or open the menu any more
        $game_temp.message_window_showing = false
      end
      "Closed the item storage"
    when "relearn"
      pk, = party_mon(cmd["pid"])
      raise "Eggs can't learn moves" if pk.egg?
      raise "#{pk.name} has no moves to relearn" if !pk.can_relearn_move?
      pbRelearnMoveScreen(pk) ? "#{pk.name} learned a move" : "#{pk.name} didn't learn a move"
    when "forget_move"
      pk, = party_mon(cmd["pid"])
      idx = cmd["index"].to_i
      raise "#{pk.name} must keep at least one move" if pk.numMoves <= 1
      m = pk.moves[idx]
      raise "No move in that slot" if !m
      name = m.name
      pk.forget_move_at_index(idx)
      "#{pk.name} forgot #{name}"
    when "nickname"
      pk, = party_mon(cmd["pid"])
      raise "Eggs can't be nicknamed" if pk.egg?
      if cmd["ingame"]
        name = pbEnterPokemonName(_INTL("{1}'s nickname?", pk.speciesName), 0, Pokemon::MAX_NAME_SIZE, "", pk)
      else
        name = cmd["name"].to_s.strip[0, Pokemon::MAX_NAME_SIZE]
      end
      pk.name = (name.nil? || name.empty?) ? nil : name
      "Nickname: #{pk.name}"
    when "teach_tm"
      pk, idx = party_mon(cmd["pid"])
      itm = need_item(cmd["item"])
      raise "#{itm.name} is not a TM/HM" if !itm.is_machine? || !itm.move
      mname = GameData::Move.get(itm.move).name
      raise "Eggs can't learn moves" if pk.egg?
      raise "#{pk.name} already knows #{mname}" if pk.hasMove?(itm.move)
      raise "#{pk.name} can't learn #{mname}" if !pk.compatible_with_move?(itm.move)
      ok = with_party_screen(idx, _INTL("Teach {1}?", mname)) { |s| pbUseItemOnPokemon(itm.id, pk, s) }
      ok ? "#{pk.name} learned #{mname}" : "#{pk.name} did not learn #{mname}"
    when "use_item"
      itm = need_item(cmd["item"])
      if cmd["pid"].nil?
        ret = pbUseItem($PokemonBag, itm.id)
        pbUseKeyItemInField(itm.id) if ret == 2
        return ret.to_i > 0 ? "Used #{itm.name}" : "#{itm.name} was not used"
      end
      pk, idx = party_mon(cmd["pid"])
      raise "#{itm.name} can't be used on a Pokémon" if !pbCanUseOnPokemon?(itm.id)
      raise "Items can't be used on an Egg" if pk.egg? || !pbCheckUseOnPokemon(itm.id, pk, nil)
      before = pk.species
      ok = with_party_screen(idx, _INTL("Use on which Pokémon?")) { |s| pbUseItemOnPokemon(itm.id, pk, s) }
      next_msg = pk.species != before ? " – it evolved into #{pk.speciesName}!" : ""
      ok ? "Used #{itm.name} on #{pk.name}#{next_msg}" : "#{itm.name} had no effect on #{pk.name}"
    when "give_item"
      pk, idx = party_mon(cmd["pid"])
      itm = need_item(cmd["item"])
      raise "The #{itm.name} can't be held" if !itm.can_hold?
      raise "Eggs can't hold items" if pk.egg?
      ok = with_party_screen(idx, _INTL("Give to which Pokémon?")) { |s| pbGiveItemToPokemon(itm.id, pk, s, idx) }
      ok ? "#{pk.name} is holding the #{itm.name}" : "Nothing changed"
    when "take_item"
      pk, idx = party_mon(cmd["pid"])
      raise "#{pk.name} isn't holding anything" if !pk.hasItem?
      name = GameData::Item.get(pk.item_id).name rescue pk.item.to_s
      ok = with_party_screen(idx, _INTL("Take the held item?")) { |s| pbTakeItemFromPokemon(pk, s) }
      ok ? "Took the #{name} from #{pk.name}" : "Nothing changed"
    when "trade_evolve"
      pk = find_pokemon(cmd["pid"].to_i)
      raise "Pokémon not found" if !pk
      raise "Eggs can't evolve" if pk.egg?
      newsp = (pk.check_evolution_on_trade(pk) rescue nil)
      # trade for a certain species: just pretend the partner is there
      if !newsp && !(pk.hasItem?(:EVERSTONE) rescue false)
        ev = (pk.species_data.get_evolutions(true) rescue []).find { |e| e[1] == :TradeSpecies && !e[3] }
        newsp = ev[0] if ev
      end
      raise "#{pk.name} can't evolve by trade right now" if !newsp
      before = pk.species
      evolve_scene(pk, newsp)
      pk.species != before ? "#{GameData::Species.get(before).name} evolved into #{pk.speciesName}!" : "#{pk.name} did not evolve"
    when "hatch"
      pk, = party_mon(cmd["pid"])
      raise "That is not an Egg" if !pk.egg?
      pk.steps_to_hatch = 0
      pbHatch(pk)
      "#{pk.speciesName} hatched!"
    when "level_cap"
      n = cmd["cap"].to_i
      @level_cap = n > 0 ? [n, (GameData::GrowthRate.max_level rescue 100)].min : nil
      write_field
      @level_cap ? "Level cap: Lv #{@level_cap}" : "Level cap off"
    when "encounters"
      @enc_off = !cmd["on"]
      write_field
      @enc_off ? "Wild encounters off" : "Wild encounters on"
    when "give_group"
      give_group(cmd["group"].to_s, cmd["qty"])
    when "clean_tms"
      raise "This game does use its HMs" if FUSION
      remove_unused_machines
    when "catch_all"
      @catch_all = cmd["on"] ? true : false
      write_field
      @catch_all ? "Every ball catches now" : "Normal catch chances"
    when "rebattle", "grow"
      raise "The rebattle plugin is not installed" if !defined?(DualScreenRebattle)
      DualScreenRebattle.command(cmd)
    when "battle_use", "bag_use", "bag_give", "bag_take"
      raise "The bag plugin is not installed" if !defined?(DualScreenItems)
      DualScreenItems.command(cmd)
    when "field_alert"
      @alert_on = !!cmd["on"]
      write_field
      @alert_on ? "Wild alert banner on" : "Wild alert banner off"
    else
      nil
    end
  end

  # called around pbGainExpOne
  def capped_exp(battle, orig, args, blk)
    cap = @level_cap
    pkmn = (battle.pbParty(0)[args[0]] rescue nil) if cap
    return battle.send(orig, *args, &blk) if !cap || !pkmn
    if pkmn.level >= cap
      (pkmn.calc_stats rescue nil)   # EVs from this foe still count
      return nil
    end
    @exp_limit = (pkmn.growth_rate.minimum_exp_for_level(cap) rescue nil)
    begin
      battle.send(orig, *args, &blk)
    ensure
      @exp_limit = nil
    end
  end

  # banner at the start of a wild battle, no message box
  def wild_alert(battle)
    return if !@alert_on || !(battle.wildBattle? rescue false)
    foes = (battle.pbParty(1) rescue []).compact
    shiny = foes.find { |p| (p.shiny? rescue false) }
    fresh = foes.find { |p| !(($Trainer.pokedex.owned?(p.species)) rescue true) }
    return if !shiny && !fresh
    pk = shiny || fresh
    name = (GameData::Species.get(pk.species).name rescue pk.name)
    if shiny
      msg = "★ Shiny #{name}!" + (fresh && fresh.equal?(shiny) ? " (not caught yet)" : "")
    else
      msg = "New! #{name} – not caught yet"
    end
    @alert = { "t" => Time.now.to_f, "msg" => msg, "kind" => shiny ? "shiny" : "new",
               "icon" => mon_picture(pk) }
    DualScreenBanner.show(msg, shiny ? :shiny : :new)
    write_field
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end
end

# banner at the top of the screen, about 3 seconds
module DualScreenBanner
  H = 34
  DURATION = 3.0
  @sprite = nil

  module_function

  def now; (System.uptime rescue Time.now.to_f); end

  def show(text, kind = :new)
    hide
    w = Graphics.width
    @vp = Viewport.new(0, 0, w, H)
    @vp.z = 999_999
    bmp = Bitmap.new(w, H)
    bg = kind == :shiny ? Color.new(150, 100, 0, 220) : Color.new(20, 70, 120, 220)
    bmp.fill_rect(0, 0, w, H, bg)
    bmp.fill_rect(0, H - 3, w, 3, kind == :shiny ? Color.new(255, 214, 64) : Color.new(120, 200, 255))
    (pbSetSystemFont(bmp) rescue nil)
    bmp.font.color = Color.new(255, 255, 255)
    bmp.draw_text(0, 2, w, H - 5, text, 1)
    @sprite = Sprite.new(@vp)
    @sprite.bitmap = bmp
    @sprite.y = -H
    @t0 = now
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    hide
    DualScreenExport.log_error(e)
  end

  def update
    return if !@sprite
    el = now - @t0
    return hide if el >= DURATION || el < 0
    @sprite.y = el < 0.25 ? (-H + H * el / 0.25).round : 0
    @sprite.opacity = el > DURATION - 0.5 ? (255 * (DURATION - el) / 0.5).round : 255
  rescue
    hide
  end

  def hide
    (@sprite.bitmap.dispose rescue nil) if @sprite
    (@sprite.dispose rescue nil) if @sprite
    (@vp.dispose rescue nil) if @vp
    @sprite = nil; @vp = nil
    nil
  end

  def visible?; !@sprite.nil?; end
end

module Graphics
  class << self
    if method_defined?(:update) && !method_defined?(:__dsbanner_update)
      alias __dsbanner_update update
      def update(*args)
        __dsbanner_update(*args)
        DualScreenBanner.update
      end
    end
  end
end

DualScreenHooks.register("PokeBattle_Battle", :pbStartBattleSendOut) do |battle, orig, args, blk|
  DualScreenCheats.wild_alert(battle)
  battle.send(orig, *args, &blk)
end

DualScreenHooks.register("PokeBattle_Battle", :pbGainExpOne) do |battle, orig, args, blk|
  DualScreenCheats.capped_exp(battle, orig, args, blk)
end

# the cap limits the EXP total while pbGainExpOne runs
if defined?(GameData::GrowthRate)
  class GameData::GrowthRate
    alias __dscap_add_exp add_exp unless method_defined?(:__dscap_add_exp)
    def add_exp(exp1, exp2)
      ret = __dscap_add_exp(exp1, exp2)
      lim = DualScreenCheats.exp_limit
      ret = [ret, [lim, exp1].max].min if lim
      ret
    end
  end
end

# Only stops encounters from walking and surfing. Fishing, Rock Smash, Headbutt and
# story battles don't pass through here.
DualScreenHooks.register("PokemonEncounters", :encounter_triggered?) do |enc, orig, args, blk|
  by_step = args.length < 3 || args[2]
  (by_step && DualScreenCheats.enc_off) ? false : enc.send(orig, *args, &blk)
end

# 4 shakes = caught. The Safari Zone has its own battle class; the Bug Contest uses the
# normal one. A trainer's Pokemon never gets here: the game blocks the ball before this.
["PokeBattle_Battle", "PokeBattle_SafariZone"].each do |k|
  DualScreenHooks.register(k, :pbCaptureCalc) do |battle, orig, args, blk|
    DualScreenCheats.catch_all ? 4 : battle.send(orig, *args, &blk)
  end
end

# IF Hoenn: wild Pokemon walk around on the map and are caught there in the Safari Zone,
# with functions of their own.
if DualScreenCheats::FUSION && Object.private_method_defined?(:should_spawn_overworld_pokemon?) &&
   !Object.private_method_defined?(:__dsfield_should_spawn)
  alias __dsfield_should_spawn should_spawn_overworld_pokemon?
  def should_spawn_overworld_pokemon?(*args)
    DualScreenCheats.enc_off ? false : __dsfield_should_spawn(*args)
  end
end

if DualScreenCheats::FUSION && Object.private_method_defined?(:pbCaptureCalc) &&
   !Object.private_method_defined?(:__dsfield_capture_calc)
  alias __dsfield_capture_calc pbCaptureCalc
  def pbCaptureCalc(*args)
    DualScreenCheats.catch_all ? 4 : __dsfield_capture_calc(*args)
  end
end
