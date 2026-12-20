# Stub test for the evolution info (Team) and the PC box export (pc.json):
#   java -jar jruby.jar tools/test_pc_evo.rb
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
Dir.chdir(Dir.mktmpdir)

def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

# ---- minimal game stubs --------------------------------------------------------
class Scene_Map; def update; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; @h ||= EventHandler.new; end; def self.onMapChange=(v); end; end
module Graphics
  @fc = 0
  def self.frame_count; @fc; end
  def self.update; @fc += 1; end
end
module GameData
  class Evolution
    attr_reader :parameter, :minimum_level, :level_up_proc, :use_item_proc, :on_trade_proc, :on_battle_proc, :in_event_proc
    DATA = {}
    def initialize(h); h.each { |k, v| instance_variable_set("@#{k}", v) }; @minimum_level ||= 0; end
    def self.register(h); DATA[h[:id]] = new(h); end
    def self.get(id); DATA.fetch(id); end
    def call_level_up(*a); @level_up_proc ? @level_up_proc.call(*a) : nil; end
    def call_use_item(*a); @use_item_proc ? @use_item_proc.call(*a) : nil; end
  end
  Evolution.register(id: :Level, parameter: Integer, level_up_proc: proc { |pk, p| pk.level >= p })
  Evolution.register(id: :Item, parameter: :Item, use_item_proc: proc { |pk, p, it| it == p })
  Evolution.register(id: :Trade, on_trade_proc: proc { true })
  Evolution.register(id: :Happiness, minimum_level: 1, level_up_proc: proc { |pk, p| pk.happiness >= 160 })
  Named = Struct.new(:name)
  class Species
    EVOS = { CHARMANDER: [[:CHARMELEON, :Level, 16, false]],
             PIKACHU: [[:RAICHU, :Item, :THUNDERSTONE, false], [:PICHU, :None, nil, true]],
             HAUNTER: [[:GENGAR, :Trade, nil, false]],
             GOLBAT: [[:CROBAT, :Happiness, nil, false]] }
    def self.get(s); Named.new(s.to_s.capitalize); end
    def self.icon_filename(s); "Graphics/Pokemon/Icons/#{s}"; end
    def self.icon_filename_from_pokemon(pk); icon_filename(pk.species); end
  end
  class Item
    def self.get(i); Named.new("Thunder Stone"); end
    def self.icon_filename(i); "Graphics/Items/#{i}"; end
  end
end
class Pokemon
  attr_accessor :species, :level, :happiness, :item, :name
  def initialize(sp, lv, hap = 70, item = nil); @species, @level, @happiness, @item, @name = sp, lv, hap, item, sp.to_s.capitalize; end
  def egg?; false; end
  def shiny?; false; end
  def hasItem?(i); @item == i; end
  def species_data; Struct.new(:ev).new(GameData::Species::EVOS[@species] || []).tap { |d| def d.get_evolutions(_x); ev; end }; end
  def moves; []; end
  def type1; :FIRE; end
  def type2; :FIRE; end
  def hp; 10; end
  def totalhp; 10; end
  def status; :NONE; end
end
class Bag; def pbHasItem?(i); i == :THUNDERSTONE; end; end
class Trainer; def owned?(s); s == :RAICHU; end; end
$PokemonBag = Bag.new
$Trainer = Trainer.new

class Box; attr_reader :name; def initialize(n); @name = n; end; end
class Storage
  attr_accessor :currentBox, :party
  def initialize; @currentBox = 0; @box = Array.new(30); @box[0] = Pokemon.new(:CHARMANDER, 17); @box[1] = Pokemon.new(:PIKACHU, 20); @party = [Pokemon.new(:HAUNTER, 30)]; end
  def maxBoxes; 8; end
  def maxPokemon(b); 30; end
  def [](b, i = nil); i.nil? ? Box.new("Box 1") : @box[i]; end
end
class StorageScreen; attr_accessor :held; def pbHeldPokemon; @held; end; end
class PokemonStorageScene
  attr_reader :log
  def pbStartBox(screen, cmd); @screen = screen; @storage = screen.instance_variable_get(:@storage); @log = [:start]; pbUpdateOverlay(0); end
  def pbUpdateOverlay(selection, party = nil); @log.push([:overlay, selection]); end
  def pbCloseBox; @log.push(:close); end
  def update; @log.push(:update) if @log; end
  def pbHardRefresh; @log.push(:hard_refresh); end
  def pbDisplay(m); @log.push([:display, m]); end
end

load File.join(GAME, "DualScreenExport.rb")
def read_pc; File.exist?("DualScreen/pc.json") ? File.read("DualScreen/pc.json") : ""; end

# ---- evolution info ------------------------------------------------------------
e = DualScreenExport.evo_info(Pokemon.new(:CHARMANDER, 15))
check "level evo described", e.length == 1 && e[0]["method"] == "Level" && e[0]["param"] == 16 && e[0]["when"] == "levelup"
check "level evo not ready below level", e[0]["ready"] == false
check "level evo ready at/above level", DualScreenExport.evo_info(Pokemon.new(:CHARMANDER, 16))[0]["ready"] == true
e = DualScreenExport.evo_info(Pokemon.new(:PIKACHU, 5))
check "prevolution skipped", e.length == 1 && e[0]["to"] == "Raichu"
check "item evo: name, icon, in bag", e[0]["param"] == "Thunder Stone" && e[0]["item_icon"].end_with?("THUNDERSTONE") && e[0]["have"] == true && e[0]["ready"] == true && e[0]["when"] == "item"
check "target owned flag", e[0]["owned"] == true
e = DualScreenExport.evo_info(Pokemon.new(:HAUNTER, 30))
check "trade evo only described", e[0]["when"] == "trade" && !e[0].key?("ready")
e = DualScreenExport.evo_info(Pokemon.new(:GOLBAT, 30, 120))
check "happiness evo reports happiness", e[0]["happiness"] == 120 && e[0]["ready"] == false && e[0]["min"] == 1
check "no evolutions -> empty", DualScreenExport.evo_info(Pokemon.new(:TAUROS, 30)) == []
m = DualScreenExport.mon_info(Pokemon.new(:CHARMANDER, 16, 70, :EVERSTONE))
check "mon_info has evo + everstone", m["evo"].length == 1 && m["everstone"] == true

# ---- PC box export -------------------------------------------------------------
storage = Storage.new
screen = StorageScreen.new; screen.instance_variable_set(:@storage, storage)
scene = PokemonStorageScene.new
scene.pbStartBox(screen, 0)
check "original pbStartBox still runs", scene.log.first == :start
7.times { Graphics.update }
check "pc.json written on open", read_pc.include?('"open":true') && read_pc.include?('"box_name":"Box 1"')
check "hovered mon = slot 0", read_pc.include?('"mon":{') && read_pc.include?('"name":"Charmander"')
check "box grid has 30 slots", read_pc.scan(/null/).length >= 28
check "box mini flags evo ready", read_pc.include?('"evo_ready":true')
File.delete("DualScreen/pc.json")
scene.pbUpdateOverlay(1)
3.times { Graphics.update }
check "no write while cursor is moving", read_pc == ""
6.times { Graphics.update }
check "write after cursor rests", read_pc.include?('"sel":1') && read_pc.include?('"to":"Raichu"')
scene.pbUpdateOverlay(0, storage.party)
7.times { Graphics.update }
check "party slot in PC", read_pc.include?('"in_party":true') && read_pc.include?('"name":"Haunter"')
screen.held = Pokemon.new(:GOLBAT, 22)
scene.pbUpdateOverlay(5)
7.times { Graphics.update }
check "held mon wins", read_pc.include?('"held":true') && read_pc.include?('"name":"Golbat"')
scene.pbUpdateOverlay(-1)
scene.pbCloseBox
check "original close runs", scene.log.last == :close
check "closed -> open:false right away", read_pc.include?('"open":false')
10.times { Graphics.update }
check "nothing written after close", read_pc.include?('"open":false')
# ---- "Use <stone>" command from the companion ---------------------------------------
class PokeBattle_Battle; def pbCommandPhase; end; def pbEndOfBattle; end; end
class PokemonEncounters; def choose_wild_pokemon(*a); nil; end; end
def pbGenerateWildPokemon(*a); nil; end
module PluginManager; def self.runPlugins; end; end
def pbSEPlay(*a); end
class Pokemon
  attr_accessor :personalID
  def speciesName; @species.to_s.capitalize; end
  def check_evolution_on_use_item(item); @species == :PIKACHU && item == :THUNDERSTONE && !hasItem?(:EVERSTONE) ? :RAICHU : nil; end
end
module GameData; class Item; def self.exists?(i); i == :THUNDERSTONE; end; end; end
$used = []
def pbUseItemOnPokemon(item, pk, scene)
  scene.pbClearAnnotations; scene.pbHardRefresh   # no-ops on the stand-in scene
  $used << [item, pk.personalID]; pk.species = pk.check_evolution_on_use_item(item); true
end
load File.join(GAME, "DualScreenCheats.rb")
class Trainer; attr_accessor :party; end
pika_party = Pokemon.new(:PIKACHU, 20); pika_party.personalID = 111
pika_box = Pokemon.new(:PIKACHU, 30); pika_box.personalID = 222
$Trainer.party = [pika_party]
class Storage; def place(i, pk); @box[i] = pk; end; end
$PokemonStorage = Storage.new; $PokemonStorage.place(5, pika_box)
check "mon_info exports pid + item_id", DualScreenExport.mon_info(pika_party)["pid"] == 111 && DualScreenExport.evo_info(pika_party)[0]["item_id"] == "THUNDERSTONE"
msg = DualScreenCheats.run({ "op" => "use_evo_item", "pid" => 222, "item" => "THUNDERSTONE" })
check "evolves a Pokémon in a PC box", msg == "Evolved into Raichu!" && pika_box.species == :RAICHU && $used == [[:THUNDERSTONE, 222]]
err = (DualScreenCheats.run({ "op" => "use_evo_item", "pid" => 999, "item" => "THUNDERSTONE" }) rescue $!.message)
check "unknown pid refused", err == "Pokémon not found"
pika_party.item = :EVERSTONE
err = (DualScreenCheats.run({ "op" => "use_evo_item", "pid" => 111, "item" => "THUNDERSTONE" }) rescue $!.message)
check "refused when it can't evolve (Everstone)", err.include?("can't evolve") && pika_party.species == :PIKACHU
class Bag; def pbHasItem?(i); false; end; end
err = (DualScreenCheats.run({ "op" => "use_evo_item", "pid" => 111, "item" => "THUNDERSTONE" }) rescue $!.message)
check "refused without the stone", err == "No Thunder Stone in your bag"
# waits while an event runs
$game_system = Struct.new(:map_interpreter).new(Struct.new(:r) { def running?; r; end }.new(true))
File.write(DualScreenCheats::CMD_FILE, '[{"op":"use_evo_item","pid":111,"item":"THUNDERSTONE"}]')
DualScreenCheats.process_commands
check "command kept while an event is running", File.exist?(DualScreenCheats::CMD_FILE)
$game_system.map_interpreter.r = false
DualScreenCheats.process_commands
check "command processed once free", !File.exist?(DualScreenCheats::CMD_FILE) && File.read(DualScreenCheats::RESULT_FILE).include?("No Thunder Stone")
# ---- inside the open PC box ------------------------------------------------------
class Bag; def pbHasItem?(i); i == :THUNDERSTONE; end; end
pika_party.item = nil
$game_system.map_interpreter.r = false
pcs = PokemonStorageScene.new
pcs.pbStartBox(screen, 0)
File.write(DualScreenCheats::CMD_FILE, '[{"op":"money","value":5},{"op":"use_evo_item","pid":111,"item":"THUNDERSTONE"}]')
25.times { pcs.update }
check "mixed commands wait for the overworld while in the PC", File.exist?(DualScreenCheats::CMD_FILE) && pika_party.species == :PIKACHU
$used.clear
File.write(DualScreenCheats::CMD_FILE, '[{"op":"use_evo_item","pid":111,"item":"THUNDERSTONE"},{"op":"use_evo_item","pid":111,"item":"THUNDERSTONE"}]')
25.times { pcs.update }
check "item evolution runs inside the PC", !File.exist?(DualScreenCheats::CMD_FILE) && pika_party.species == :RAICHU
check "double tap used the stone only once", $used == [[:THUNDERSTONE, 111]]
check "box screen refreshed", pcs.log.include?(:hard_refresh)
check "pc scene released afterwards", DualScreenCheats.instance_variable_get(:@pc_scene).nil?
# ---- sort all boxes --------------------------------------------------------------
SortMon = Struct.new(:name, :num, :type1, :level, :egg) do
  def species_data; Struct.new(:id_number).new(num); end
  def form; 0; end
  def species; name.to_sym; end
  def egg?; !!egg; end
end
module GameData; class Type; ORDER = { NORMAL: 0, FIRE: 1, WATER: 2, GRASS: 3 }; def self.get(t); Struct.new(:id_number).new(ORDER[t]); end; end; end
class MultiStorage
  def initialize(boxes, size); @b = Array.new(boxes) { Array.new(size) }; end
  def maxBoxes; @b.length; end
  def maxPokemon(b); @b[b].length; end
  def [](b, i); @b[b][i]; end
  def []=(b, i, v); @b[b][i] = v; end
  def all; @b.flatten; end
end
saved_storage = $PokemonStorage
st = MultiStorage.new(3, 4)
st[0, 1] = SortMon.new("Squirtle", 7, :WATER, 5)
st[0, 3] = SortMon.new("Egg", 1, :GRASS, 1, true)
st[1, 0] = SortMon.new("Charmander", 4, :FIRE, 8)
st[1, 2] = SortMon.new("Bulbasaur", 1, :GRASS, 5)
st[2, 1] = SortMon.new("Pidgey", 16, :NORMAL, 3)
st[2, 3] = SortMon.new("Bulbasaur", 1, :GRASS, 12)
$PokemonStorage = st
names = -> { st.all.compact.map { |m| m.name + (m.name == "Bulbasaur" ? m.level.to_s : "") } }
msg = DualScreenCheats.run({ "op" => "sort_boxes", "by" => "number" })
check "sort by number, from box 1, eggs last", names.() == %w[Bulbasaur12 Bulbasaur5 Charmander Squirtle Pidgey Egg] && st.all[0, 6].none?(&:nil?)
check "sort message", msg == "Sorted 6 Pokémon by Pokédex number into box 1–2"
DualScreenCheats.run({ "op" => "sort_boxes", "by" => "number", "reverse" => true })
check "reverse keeps eggs last", names.() == %w[Pidgey Squirtle Charmander Bulbasaur5 Bulbasaur12 Egg]
DualScreenCheats.run({ "op" => "sort_boxes", "by" => "type" })
check "sort by type then number", names.() == %w[Pidgey Charmander Squirtle Bulbasaur12 Bulbasaur5 Egg]
check "nothing lost", st.all.compact.length == 6 && st.all.length == 12
empty = MultiStorage.new(2, 3); $PokemonStorage = empty
check "empty boxes refused", (DualScreenCheats.run({ "op" => "sort_boxes", "by" => "number" }) rescue $!.message) == "Your boxes are empty"
# inside the PC: refused while holding a Pokémon, runs + refreshes otherwise
$PokemonStorage = st
screen.held = SortMon.new("Held", 99, :FIRE, 1)
pcs2 = PokemonStorageScene.new; pcs2.pbStartBox(screen, 0)
File.write(DualScreenCheats::CMD_FILE, '[{"op":"sort_boxes","by":"number"}]')
25.times { pcs2.update }
check "sort in PC refused while holding", File.read(DualScreenCheats::RESULT_FILE).include?("Put down") && names.().first == "Pidgey"
screen.held = nil
File.write(DualScreenCheats::CMD_FILE, '[{"op":"sort_boxes","by":"number"}]')
25.times { pcs2.update }
check "sort runs inside the PC", names.().first == "Bulbasaur12" && pcs2.log.include?(:hard_refresh)
# ---- review fixes (2026-12-21) ----------------------------------------------------
check "icon cache hooked on the class method", GameData::Species.singleton_class.private_instance_methods(false).concat(GameData::Species.singleton_class.instance_methods(false)).any? { |m| m.to_s.start_with?("__dshook_icon_filename") } && GameData::Species.icon_filename(:PIKACHU).equal?(GameData::Species.icon_filename(:PIKACHU))
# no commands while the game's own PC dialogs / box slides run
DualScreenPC.busy_enter
File.write(DualScreenCheats::CMD_FILE, '[{"op":"sort_boxes","by":"type"}]')
25.times { pcs2.update }
check "no command while a PC menu is open", File.exist?(DualScreenCheats::CMD_FILE)
DualScreenPC.busy_leave
25.times { pcs2.update }
check "command runs once the menu is closed", !File.exist?(DualScreenCheats::CMD_FILE)
# "PC" tapped again while the box is open: answered, not queued (would reopen it)
File.write(DualScreenCheats::CMD_FILE, '[{"op":"pc_open","id":"a"},{"op":"pc_open","id":"b"}]')
25.times { pcs2.update }
check "pc_open while PC open is dropped", !File.exist?(DualScreenCheats::CMD_FILE) && File.read(DualScreenCheats::RESULT_FILE).include?("already open")
File.write(DualScreenCheats::CMD_FILE, '[{"op":"pc_open"},{"op":"sort_boxes","by":"number"}]')
25.times { pcs2.update }
check "other PC command still runs", !File.exist?(DualScreenCheats::CMD_FILE) && names.().first == "Bulbasaur12"
# box entries reused on plain cursor moves
a = DualScreenPC.box_minis(st, 0); b = DualScreenPC.box_minis(st, 0)
check "box entries cached", a.equal?(b)
st[0, 2] = SortMon.new("Mew", 151, :NORMAL, 5)
check "cache refreshed when the box changes", !DualScreenPC.box_minis(st, 0).equal?(a)
$PokemonStorage = saved_storage
puts "ALL OK"
