# Tests the field commands in DualScreenCheats.rb with a fake game.
# java -jar jruby.jar tools/test_field.rb
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
SHARED = File.expand_path("../game/shared", __dir__)
Dir.chdir(Dir.mktmpdir)

def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

# stubs
$log = []
class Scene_Map; def update; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; @h ||= EventHandler.new; end; def self.onMapChange=(v); end; end
module PluginManager; def self.runPlugins; end; end
def pbGenerateWildPokemon(*a); nil; end
def _INTL(s, *a); a.each_with_index { |v, i| s = s.gsub("{#{i + 1}}", v.to_s) }; s; end
def pbSEPlay(*a); end
module Graphics
  @fc = 0
  def self.frame_count; @fc; end
  def self.frame_rate; 40; end
  def self.width; 512; end
  def self.update; @fc += 1; end
end
class Color; def initialize(*a); end; end
class Font; attr_accessor :color; end
class Bitmap
  attr_reader :font, :texts
  def initialize(w, h); @font = Font.new; @texts = []; end
  def fill_rect(*a); end
  def draw_text(*a); @texts << a[4]; end
  def dispose; @disposed = true; end
end
class Viewport; attr_accessor :z; def initialize(*a); end; def dispose; end; end
class Sprite; attr_accessor :bitmap, :y, :opacity; def initialize(vp); end; def dispose; $log << :banner_disposed; end; end
module System; @t = 1000.0; def self.uptime; @t; end; def self.advance(s); @t += s; end; end

module GameData
  class Species
    Data = Struct.new(:id, :species, :name)
    NAMES = { PIKACHU: "Pikachu", RAICHU: "Raichu", HAUNTER: "Haunter", GENGAR: "Gengar", PIDGEY: "Pidgey", ODDISH: "Oddish", TOGEPI: "Togepi", KARRABLAST: "Karrablast", ESCAVALIER: "Escavalier" }
    def self.exists?(s); NAMES.key?(s.to_s.to_sym); end
    def self.get(s); Data.new(s.to_sym, s.to_sym, NAMES[s.to_sym]); end
    def self.icon_filename_from_pokemon(pk); "Graphics/Pokemon/Icons/#{pk.species}"; end
  end
  class Item
    attr_reader :id, :name, :field_use, :move
    def initialize(id, name, fu, move = nil, important = false); @id, @name, @field_use, @move, @imp = id, name, fu, move, important; end
    def is_machine?; [3, 4, 6].include?(@field_use); end
    def can_hold?; !@imp; end
    ALL = { POTION: new(:POTION, "Potion", 1), TM24: new(:TM24, "TM24", 3, :THUNDERBOLT), TM13: new(:TM13, "TM13", 3, :ICEBEAM),
            REPEL: new(:REPEL, "Repel", 2), BICYCLE: new(:BICYCLE, "Bicycle", 2, nil, true), LEFTOVERS: new(:LEFTOVERS, "Leftovers", 0) }
    def self.exists?(i); ALL.key?(i); end
    def self.get(i); ALL.fetch(i.to_sym); end
    def self.try_get(i); ALL[i]; end
  end
  class Move
    def self.get(m); Struct.new(:name).new(m.to_s.capitalize); end
  end
  class GrowthRate
    def self.max_level; 100; end
    def minimum_exp_for_level(l); l * l * l; end
    def add_exp(a, b); [a + b, 1_000_000].min; end
  end
end
module ItemHandlers
  def self.hasOutHandler(i); [:REPEL, :BICYCLE].include?(i); end
  def self.hasUseOnPokemon(i); i == :POTION; end
end
class Pokemon
  MAX_NAME_SIZE = 10
  MoveS = Struct.new(:id, :name)
  attr_accessor :species, :level, :name, :personalID, :item, :steps_to_hatch, :exp, :shiny
  attr_reader :moves
  def initialize(sp, lv, pid, moves = [:TACKLE]); @species, @level, @personalID = sp, lv, pid; @moves = moves.map { |m| MoveS.new(m, m.to_s.capitalize) }; @steps_to_hatch = 0; @exp = lv * lv * lv; end
  def egg?; @steps_to_hatch > 0; end
  def shiny?; !!@shiny; end
  def speciesName; GameData::Species::NAMES[@species]; end
  def name; @name || speciesName; end
  def numMoves; @moves.length; end
  def hasMove?(m); @moves.any? { |x| x.id == m }; end
  def forget_move_at_index(i); @moves.delete_at(i); end
  def compatible_with_move?(m); m == :THUNDERBOLT && @species == :PIKACHU; end
  def can_relearn_move?; @species == :PIKACHU; end
  def hasItem?(i = nil); i ? @item == i : !@item.nil?; end
  def item_id; @item; end
  def growth_rate; GameData::GrowthRate.new; end
  def calc_stats; end
  def check_evolution_on_trade(_o); @species == :HAUNTER ? :GENGAR : nil; end
  def species_data; o = Object.new; sp = @species; o.define_singleton_method(:get_evolutions) { |_x| sp == :KARRABLAST ? [[:ESCAVALIER, :TradeSpecies, :SHELMET, false]] : [] }; o; end
end
class Bag
  def initialize; @items = { POTION: 3, TM24: 1, TM13: 1, REPEL: 2, LEFTOVERS: 1 }; end
  def pockets; [nil, @items.map { |k, v| [k, v] }]; end
  def pbHasItem?(i); @items[i].to_i > 0; end
  def pbDeleteItem(i, n = 1); @items[i] -= n; end
  def qty(i); @items[i]; end
end
class Dex; def owned?(s); s == :PIDGEY; end; end
class Trainer; attr_accessor :party; def pokedex; Dex.new; end; end
class GameMap; attr_accessor :map_id; end
$game_map = GameMap.new; $game_map.map_id = 38
$Trainer = Trainer.new
$PokemonBag = Bag.new
$PokemonStorage = Object.new
$PokemonEncounters = Object.new

# screens the commands open, only recorded here
def pbFadeOutIn(*a); $log << :fade; yield; end
def pbFadeOutInWithMusic(*a); $log << :fade_music; yield; end
class PokemonParty_Scene; def pbSelect(i); $log << [:select, i]; end; end
class PokemonPartyScreen
  def initialize(scene, party); @scene = scene; end
  def pbStartScene(help, _n); $log << [:party_screen, help]; end
  def pbEndScene; $log << :party_end; end
end
class PokemonStorageScene; def pbStartBox(*a); end; def pbUpdateOverlay(*a); end; def update(*a); end; def pbCloseBox(*a); end; end
class PokemonStorageScreen; def initialize(s, st); end; def pbStartScreen(c); $log << [:storage, c]; end; end
module CommonBattle; def pbCaptureCalc(*a); 1; end; end
class PokeBattle_Battle; include CommonBattle; end
class PokeBattle_SafariZone; include CommonBattle; end
$game_temp = Struct.new(:message_window_showing).new(false)
def pbPCItemStorage; $log << :item_storage; $game_temp.message_window_showing = true; end   # the real one leaves it on too
def pbRelearnMoveScreen(pk); $log << [:relearn, pk.personalID]; true; end
def pbEnterPokemonName(help, mn, mx, init, pk); $log << [:keyboard, help]; "Sparky"; end
def pbHatch(pk); $log << [:hatch, pk.personalID, pk.steps_to_hatch]; end
def pbCanUseOnPokemon?(i); i == :POTION || GameData::Item.get(i).is_machine?; end
def pbCheckUseOnPokemon(_i, pk, _s); pk && !pk.egg?; end
def pbUseItemOnPokemon(item, pk, screen)
  raise "screen expected" unless screen.is_a?(PokemonPartyScreen)
  $log << [:use_on, item, pk.personalID]
  pk.moves << Pokemon::MoveS.new(GameData::Item.get(item).move, "Tb") if GameData::Item.get(item).is_machine?
  $PokemonBag.pbDeleteItem(item) if item == :POTION
  true
end
def pbUseItem(bag, item); $log << [:use, item]; item == :BICYCLE ? 2 : 1; end
def pbUseKeyItemInField(item); $log << [:use_field, item]; true; end
def pbGiveItemToPokemon(item, pk, scene, idx); $log << [:give, item, idx]; $PokemonBag.pbDeleteItem(item); pk.item = item; true; end
def pbTakeItemFromPokemon(pk, scene); $log << [:take, pk.item]; pk.item = nil; true; end
class PokemonEvolutionScene
  def pbStartScreen(pk, sp); @pk, @sp = pk, sp; $log << [:evo_start, sp]; end
  def pbEvolution(cancancel); $log << [:evolution, cancancel]; @pk.species = @sp; end
  def pbEndScreen; $log << :evo_end; end
end
class PokeBattle_Battle
  attr_accessor :foes, :party0, :wild
  def pbCommandPhase; end
  def pbEndOfBattle; end
  def wildBattle?; @wild; end
  def pbParty(side); side == 0 ? @party0 : @foes; end
  def pbStartBattleSendOut(s); $log << :sendout; end
  # the real one also goes through GrowthRate#add_exp
  def pbGainExpOne(idx, foe, n, share, all, msgs = true)
    pk = @party0[idx]
    pk.exp = pk.growth_rate.add_exp(pk.exp, 2000)
    pk.level += 1 while (pk.level + 1)**3 <= pk.exp
    :gained
  end
end
class PokemonEncounters; def choose_wild_pokemon(t, rolls = 1); [:PIDGEY, 3]; end; end

load File.join(GAME, "DualScreenExport.rb")
load File.join(SHARED, "DualScreenBattle.rb")
load File.join(GAME, "DualScreenCheats.rb")
load File.join(SHARED, "DualScreenField.rb")
DC = DualScreenCheats
run = ->(c) { DC.run(c) }
err = ->(c) { begin DC.run(c); nil; rescue => e; e.message; end }
field = -> { File.read(DC::FIELD_FILE, encoding: "UTF-8") }

pika = Pokemon.new(:PIKACHU, 20, 1, [:THUNDERSHOCK, :GROWL])
haunter = Pokemon.new(:HAUNTER, 30, 2)
egg = Pokemon.new(:TOGEPI, 1, 3); egg.steps_to_hatch = 500
$Trainer.party = [pika, haunter, egg]

# editor data
info = DC.item_use_info(GameData::Item.get(:TM24))
check "TM item info: field use + move + use on Pokémon", info["fu"] == 3 && info["move"] == "THUNDERBOLT" && info["useon"] && info["hold"]
info = DC.item_use_info(GameData::Item.get(:BICYCLE))
check "key item info: usable from bag, not holdable", info["out"] && !info["hold"] && !info["useon"]
ff = DC.field_fields(pika)
check "party export: compatible TMs in the bag + relearn flag", ff["tm_ok"] == ["TM24"] && ff["relearn"] == true
check "eggs get no TM list", DC.field_fields(egg) == {}

# wild pin
enc = PokemonEncounters.new
check "no pin -> normal encounter", enc.choose_wild_pokemon(:Land) == [:PIDGEY, 3]
msg = run.({ "op" => "wild_pin", "species" => "ODDISH", "method" => "Land", "min" => 10, "max" => 12 })
check "pin message", msg.start_with?("Pinned: Oddish (Lv 10–12)")
check "field.json has the pin", field.().include?('"sp":"ODDISH"') && field.().include?('"map":38')
r = enc.choose_wild_pokemon(:LandNight)
check "pinned species on the same method (any time of day)", r[0] == :ODDISH && (10..12).include?(r[1])
check "levels stay in the row's range", 30.times.map { enc.choose_wild_pokemon(:Land)[1] }.all? { |l| (10..12).include?(l) }
check "other methods unchanged", enc.choose_wild_pokemon(:Water) == [:PIDGEY, 3] && enc.choose_wild_pokemon(:OldRod) == [:PIDGEY, 3]
$game_map.map_id = 39
check "map change -> pin ignored", enc.choose_wild_pokemon(:Land) == [:PIDGEY, 3]
DC.field_tick
check "map change -> pin cleared in field.json", DC.pin.nil? && field.().include?('"pin":null')
$game_map.map_id = 38
run.({ "op" => "wild_pin", "species" => "ODDISH", "method" => "OldRod", "min" => 5, "max" => 5 })
check "rod pin only for that rod", enc.choose_wild_pokemon(:GoodRod) == [:PIDGEY, 3] && enc.choose_wild_pokemon(:OldRod) == [:ODDISH, 5]
check "unpin", run.({ "op" => "wild_pin", "species" => nil }) == "Wild pin removed" && enc.choose_wild_pokemon(:OldRod) == [:PIDGEY, 3]
check "unknown species refused", err.({ "op" => "wild_pin", "species" => "MISSINGNO", "method" => "Land" }) == "Unknown species"

# PC anywhere
$log.clear
check "pc_open opens the storage screen", run.({ "op" => "pc_open" }).include?("Pokémon storage") && $log == [:fade, [:storage, 0]]
$log.clear
check "pc_items opens item storage", run.({ "op" => "pc_items" }).include?("item storage") && $log == [:item_storage]
check "pc_items gives control back", $game_temp.message_window_showing == false

# Pokémon Center services
$log.clear
check "relearn", run.({ "op" => "relearn", "pid" => 1 }) == "Pikachu learned a move" && $log == [[:relearn, 1]]
check "relearn refused without moves", err.({ "op" => "relearn", "pid" => 2 }) == "Haunter has no moves to relearn"
check "unknown pid refused", err.({ "op" => "relearn", "pid" => 99 }) == "Only for Pokémon in your party"
check "forget a move", run.({ "op" => "forget_move", "pid" => 1, "index" => 1 }) == "Pikachu forgot Growl" && pika.numMoves == 1
check "never the last move", err.({ "op" => "forget_move", "pid" => 1, "index" => 0 }).include?("at least one move") && pika.numMoves == 1
check "nickname from the app (cut to max length)", run.({ "op" => "nickname", "pid" => 1, "name" => "  Zappy McZapface " }) == "Nickname: Zappy McZa"
$log.clear
check "nickname with the in-game keyboard", run.({ "op" => "nickname", "pid" => 1, "ingame" => true }) == "Nickname: Sparky" && $log[0][0] == :keyboard
run.({ "op" => "nickname", "pid" => 1, "name" => "" })
check "empty nickname -> species name", pika.name == "Pikachu"
check "eggs can't be nicknamed", err.({ "op" => "nickname", "pid" => 3, "name" => "x" }) == "Eggs can't be nicknamed"
$log.clear
check "teach a TM in the party screen", run.({ "op" => "teach_tm", "pid" => 1, "item" => "TM24" }) == "Pikachu learned Thunderbolt" &&
  $log.include?([:use_on, :TM24, 1]) && $log.include?([:select, 0]) && $log.last == :party_end
check "TM refused when it can't learn it", err.({ "op" => "teach_tm", "pid" => 2, "item" => "TM24" }) == "Haunter can't learn Thunderbolt"
check "TM refused when known", err.({ "op" => "teach_tm", "pid" => 1, "item" => "TM24" }) == "Pikachu already knows Thunderbolt"
check "TM refused when not in the bag", err.({ "op" => "teach_tm", "pid" => 1, "item" => "TM99" }) == "Unknown item"

# items
$log.clear
check "use a Potion on a party member", run.({ "op" => "use_item", "item" => "POTION", "pid" => 2 }) == "Used Potion on Haunter" && $PokemonBag.qty(:POTION) == 2 && $log.include?([:select, 1])
check "no use on eggs", err.({ "op" => "use_item", "item" => "POTION", "pid" => 3 }) == "Items can't be used on an Egg"
check "field item can't target a Pokémon", err.({ "op" => "use_item", "item" => "REPEL", "pid" => 1 }) == "Repel can't be used on a Pokémon"
$log.clear
check "use a field item", run.({ "op" => "use_item", "item" => "REPEL" }) == "Used Repel" && $log == [[:use, :REPEL]]
$PokemonBag.instance_variable_get(:@items)[:BICYCLE] = 1
$log.clear
run.({ "op" => "use_item", "item" => "BICYCLE" })
check "key item used in the field after the bag", $log == [[:use, :BICYCLE], [:use_field, :BICYCLE]]
$PokemonBag.instance_variable_get(:@items)[:POTION] = 0
check "item not in bag -> message", err.({ "op" => "use_item", "item" => "POTION", "pid" => 1 }) == "No Potion in your bag"
check "give held item", run.({ "op" => "give_item", "item" => "LEFTOVERS", "pid" => 2 }) == "Haunter is holding the Leftovers" && haunter.item == :LEFTOVERS
check "important items can't be held", err.({ "op" => "give_item", "item" => "BICYCLE", "pid" => 2 }) == "The Bicycle can't be held"
check "take held item", run.({ "op" => "take_item", "pid" => 2 }) == "Took the Leftovers from Haunter" && haunter.item.nil?
check "take refused when empty-handed", err.({ "op" => "take_item", "pid" => 2 }) == "Haunter isn't holding anything"

# trade evolution / hatch
$log.clear
check "trade evolution without a partner", run.({ "op" => "trade_evolve", "pid" => 2 }) == "Haunter evolved into Gengar!" &&
  haunter.species == :GENGAR && $log == [:fade_music, [:evo_start, :GENGAR], [:evolution, false], :evo_end]
karra = Pokemon.new(:KARRABLAST, 20, 5); $Trainer.party << karra
check "trade-for-species evolution without the partner", run.({ "op" => "trade_evolve", "pid" => 5 }) == "Karrablast evolved into Escavalier!" && karra.species == :ESCAVALIER
karra2 = Pokemon.new(:KARRABLAST, 20, 6); karra2.item = :EVERSTONE; $Trainer.party << karra2
check "Everstone blocks it", err.({ "op" => "trade_evolve", "pid" => 6 }) == "Karrablast can't evolve by trade right now"
$Trainer.party.pop(2)
check "no trade evolution -> refused", err.({ "op" => "trade_evolve", "pid" => 1 }) == "Pikachu can't evolve by trade right now"
$log.clear
check "hatch an egg now", run.({ "op" => "hatch", "pid" => 3 }) == "Togepi hatched!" && $log == [[:hatch, 3, 0]]
check "hatch refused for a non-egg", err.({ "op" => "hatch", "pid" => 1 }) == "That is not an Egg"

# UI commands wait while an event runs
$game_system = Struct.new(:map_interpreter).new(Struct.new(:r) { def running?; r; end }.new(true))
File.write(DC::CMD_FILE, '[{"op":"pc_items"}]')
DC.process_commands
check "UI command kept while an event runs", File.exist?(DC::CMD_FILE)
$game_system.map_interpreter.r = false
$log.clear
DC.process_commands
check "UI command runs once free + result written", !File.exist?(DC::CMD_FILE) && $log == [:item_storage] && File.read(DC::RESULT_FILE, encoding: "UTF-8").include?("Closed the item storage")
$game_system.map_interpreter.r = true
File.write(DC::CMD_FILE, '[{"op":"forget_move","pid":2,"index":0}]')
DC.process_commands
check "non-UI field command doesn't wait", !File.exist?(DC::CMD_FILE)
$game_system.map_interpreter.r = false

# wild alert banner
b = PokeBattle_Battle.new
b.wild = true; b.foes = [Pokemon.new(:PIDGEY, 3, 10)]; b.party0 = [pika]
$log.clear
b.pbStartBattleSendOut([])
check "owned, not shiny -> no banner", !DualScreenBanner.visible? && $log == [:sendout]
b.foes = [Pokemon.new(:ODDISH, 3, 11)]
b.pbStartBattleSendOut([])
check "uncaught -> banner + alert in field.json", DualScreenBanner.visible? && field.().include?("New! Oddish") && field.().include?('"kind":"new"')
check "original send-out still runs", $log.last == :sendout
Graphics.update
check "banner slides in", DualScreenBanner.instance_variable_get(:@sprite).y < 0
System.advance(1.0); Graphics.update
check "banner fully shown", DualScreenBanner.instance_variable_get(:@sprite).y == 0 && DualScreenBanner.instance_variable_get(:@sprite).opacity == 255
System.advance(2.2); Graphics.update
System.advance(0.5); Graphics.update
check "banner gone after ~3 s", !DualScreenBanner.visible? && $log.include?(:banner_disposed)
sh = Pokemon.new(:PIDGEY, 3, 12); sh.shiny = true; b.foes = [sh]
b.pbStartBattleSendOut([])
check "shiny -> banner", DualScreenBanner.visible? && field.().include?("★ Shiny Pidgey!")
DualScreenBanner.hide
b.wild = false; b.foes = [Pokemon.new(:ODDISH, 3, 13)]
b.pbStartBattleSendOut([])
check "trainer battle -> no banner", !DualScreenBanner.visible?
b.wild = true
run.({ "op" => "field_alert", "on" => false })
b.pbStartBattleSendOut([])
check "alert toggle off", !DualScreenBanner.visible? && field.().include?('"alert_on":false')
run.({ "op" => "field_alert", "on" => true })

# level cap
mon = Pokemon.new(:PIDGEY, 20, 20); b.party0 = [mon]
b.pbGainExpOne(0, nil, 1, [], false)
check "no cap -> normal EXP", mon.level == 21
check "set cap", run.({ "op" => "level_cap", "cap" => 22 }) == "Level cap: Lv 22" && field.().include?('"cap":22')
b.pbGainExpOne(0, nil, 1, [], false)
check "EXP clamped at the cap level", mon.level == 22 && mon.exp == 22**3
b.pbGainExpOne(0, nil, 1, [], false)
check "no EXP at the cap", mon.level == 22 && mon.exp == 22**3
check "limit reset afterwards", DC.exp_limit.nil? && GameData::GrowthRate.new.add_exp(10, 5) == 15
DC.instance_variable_set(:@field_loaded, false); DC.instance_variable_set(:@level_cap, nil)
DC.field_tick
check "cap restored from field.json", DC.level_cap == 22
run.({ "op" => "level_cap", "cap" => 0 })
b.pbGainExpOne(0, nil, 1, [], false)
check "cap off -> EXP again", DC.level_cap.nil? && mon.level == 23
check "unknown command still refused", err.({ "op" => "nope" }) == "Unknown command nope"

# 100% catch rate
both = lambda { [PokeBattle_Battle, PokeBattle_SafariZone].map { |k| k.allocate.pbCaptureCalc(nil, nil, 3, :SAFARIBALL) } }
check "normal catch chances by default", both.() == [1, 1] && field.().include?('"catch_all":false')
check "catch_all on", run.({ "op" => "catch_all", "on" => true }) == "Every ball catches now" && both.() == [4, 4]
DC.instance_variable_set(:@field_loaded, false); DC.instance_variable_set(:@catch_all, false)
DC.field_tick
check "catch_all restored from field.json", DC.catch_all == true
check "catch_all off", run.({ "op" => "catch_all", "on" => false }) == "Normal catch chances" && both.() == [1, 1]

# whole groups of items
GItem = Struct.new(:id, :pocket)
class GameData::Item
  LIST = [[:POTION, 2], [:ETHER, 2], [:POKEBALL, 3], [:SAFARIBALL, 3], [:TM01, 4], [:TM02, 4], [:HM03, 4], [:TR05, 4], [:ORANBERRY, 5], [:XATTACK, 7],
          [:BICYCLE, 8], [:SHINYCHARM, 8], [:FIRIUMZ, 8], [:SILPHSCOPE, 8], [:SECRETPOTION, 8], [:GSBALL, 8]].map { |a| GItem.new(*a) }
  def self.each; LIST.each { |i| yield i }; end
end
class GBag
  attr_reader :h
  def initialize(h); @h = Hash.new(0).merge(h); end
  def pbQuantity(i); @h[i]; end
  def pbStoreItem(i, q); @h[i] += q; true; end
  def pbDeleteItem(i, q); @h[i] -= q; true; end
end
give = lambda { |g, q| run.({ "op" => "give_group", "group" => g, "qty" => q }) }
$PokemonBag = GBag.new({ :POKEBALL => 990, :TM01 => 1 })
check "10 of every ball, never more than 999", give.("balls", 10) == "Added 10x of 2 items" && $PokemonBag.h[:POKEBALL] == 999 && $PokemonBag.h[:SAFARIBALL] == 10
check "only that group", $PokemonBag.h.length == 3
check "medicine x5", give.("medicine", 5) == "Added 5x of 2 items" && $PokemonBag.h[:ETHER] == 5
check "silly amounts are limited", give.("berries", 5000) && $PokemonBag.h[:ORANBERRY] == 999
check "all full", give.("berries", 1) == "Everything is already at the maximum"
check "TMs: one each, only missing ones", give.("tms", 99) == "Added 1 new items" && $PokemonBag.h[:TM02] == 1 && $PokemonBag.h[:TM01] == 1 && $PokemonBag.h[:HM03] == 0
check "useful key items without the story ones", give.("key", 99) == "Added 3 new items" && [:SILPHSCOPE, :SECRETPOTION, :GSBALL].all? { |i| $PokemonBag.h[i] == 0 }
check "key items again: nothing new", give.("key", 1) == "You already have all of them"
$PokemonBag.h[:HM03] = 1; $PokemonBag.h[:TR05] = 2
check "HMs and TRs can be cleaned up, TMs stay", run.({ "op" => "clean_tms" }) == "Removed 2 HMs/TRs that Fire Ash doesn't use" && $PokemonBag.h[:HM03] == 0 && $PokemonBag.h[:TR05] == 0 && $PokemonBag.h[:TM02] == 1
check "nothing left to clean up", run.({ "op" => "clean_tms" }) == "No HMs or TRs in your bag"
check "unknown group refused", err.({ "op" => "give_group", "group" => "badges" }) == "Unknown group"
check "the app can see the groups", field.().include?('"groups":["medicine","balls","tms","berries","battle","key"],"clean_tms":true')
puts "ALL OK"
