# Tests DualScreenTrack.rb (Pokédex, shiny hunt, Nuzlocke) with a fake game.
# java -jar jruby.jar tools/test_track.rb
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
SHARED = File.expand_path("../game/shared", __dir__)
Dir.chdir(Dir.mktmpdir)

def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

# stubs
class Scene_Map; def update; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; @h ||= EventHandler.new; end; def self.onMapChange=(v); end; end
module PluginManager; def self.runPlugins; :ran; end; end
class PokemonEncounters; def choose_wild_pokemon(*a); nil; end; end
def pbGenerateWildPokemon(*a); nil; end
module Graphics; @fc = 0; def self.frame_count; @fc; end; def self.update; @fc += 1; end; end
module Settings; SHINY_POKEMON_CHANCE = 16; NUMBER_BATTLED_BOOSTS_SHINY_ODDS = true; end
module MessageTypes; PlaceNames = 1; end
def pbGetMessageFromHash(_t, s); s; end
def pbGetMapNameFromId(id); { 5 => "Route 1", 6 => "Viridian City", 7 => "Viridian Mart" }[id] || "Map #{id}"; end
def pbLoadTownMapData; [[nil, nil, [[3, 4, "Route 1"], [3, 2, "Viridian City"]]]]; end
$speed_saved = nil
def save_speed_setting(v); $speed_saved = v; end

module GameData
  Pos = Struct.new(:town_map_position)
  class MapMetadata
    def self.try_get(id); { 5 => Pos.new([0, 3, 4]), 6 => Pos.new([0, 3, 2]), 7 => Pos.new([0, 3, 2]) }[id]; end
  end
  class Evolution
    Ev = Struct.new(:parameter)
    def self.get(m); Ev.new({ Level: Integer, Item: :Item }[m]); end
  end
  class Move
    M = Struct.new(:id)
    DATA = { TACKLE: 1, GROWL: 2, VINEWHIP: 3, SOLARBEAM: 4 }
    def self.each; DATA.keys.each { |k| yield M.new(k) }; end
  end
  class Item
    I = Struct.new(:id, :name, :move) do
      def is_machine?; !move.nil?; end
    end
    def self.each; yield I.new(:POTION, "Potion", nil); yield I.new(:TM22, "TM22", :SOLARBEAM); end
    def self.exists?(i); i == :SHINYCHARM; end
  end
  class Ability
    A = Struct.new(:id, :name, :description)
    def self.each; yield A.new(:OVERGROW, "Overgrow", "Powers up Grass moves."); yield A.new(:CHLOROPHYLL, "Chlorophyll", "Speed up in sun."); end
  end
  class Species
    attr_reader :id, :species, :form, :base_stats, :abilities, :hidden_abilities, :moves, :tutor_moves, :egg_moves,
                :height, :weight, :catch_rate, :growth_rate, :gender_ratio, :egg_groups
    def initialize(id, evos, prevo)
      @id = @species = id; @form = 0; @evos = evos; @prevo = prevo
      @base_stats = { HP: 45, ATTACK: 49, DEFENSE: 49, SPECIAL_ATTACK: 65, SPECIAL_DEFENSE: 65, SPEED: 45 }
      @abilities = [:OVERGROW]; @hidden_abilities = [:CHLOROPHYLL]
      @moves = [[1, :TACKLE], [3, :GROWL], [7, :VINEWHIP]]; @tutor_moves = [:SOLARBEAM]; @egg_moves = []
      @height = 7; @weight = 69; @catch_rate = 45; @growth_rate = :Parabolic; @gender_ratio = :FemaleOneEighth; @egg_groups = [:Monster, :Grass]
    end
    def name; @id.to_s.capitalize; end
    def category; "Seed"; end
    def pokedex_entry; "A strange seed was planted on its back at birth."; end
    def get_evolutions(_x = false); @evos; end
    def get_previous_species; @prevo || @species; end
    def get_baby_species; @prevo ? DATA[@prevo].get_baby_species : @species; end
    DATA = {}
    DATA[:BULBASAUR] = new(:BULBASAUR, [[:IVYSAUR, :Level, 16]], nil)
    DATA[:IVYSAUR] = new(:IVYSAUR, [], :BULBASAUR)
    DATA[:PIDGEY] = new(:PIDGEY, [], nil)
    (1..200).each { |i| DATA[:"FAKE#{i}"] = new(:"FAKE#{i}", [], nil) }   # more than one build step
    def self.each; DATA.each_value { |s| yield s }; end
    def self.get(s); DATA.fetch(s.to_sym); end
    def self.icon_filename_from_pokemon(pk); "Graphics/Pokemon/Icons/#{pk.species}"; end
  end
end

class Pokemon
  attr_accessor :species, :level, :hp, :name, :personalID
  @@pid = 1000
  def initialize(sp, lv, shiny = false); @species = sp; @level = lv; @hp = 20; @name = sp.to_s.capitalize; @shiny = shiny; @personalID = (@@pid += 1); end
  def shiny?; @shiny; end
  def egg?; false; end
end
class Dex; def number_battled_shiny_tier(sp); sp == :PIDGEY ? [2, 20] : [0, 0]; end; end
class Trainer
  attr_accessor :party
  def initialize; @party = [Pokemon.new(:BULBASAUR, 10)]; end
  def name; "Red"; end
  def id; 4242; end
  def pokedex; Dex.new; end
end
class Bag; def pbHasItem?(i); i == :SHINYCHARM; end; end
MapStub = Struct.new(:map_id)
$Trainer = Trainer.new
$PokemonBag = Bag.new
$game_map = MapStub.new(5)
$GameSpeed = 3

def pbAddPokemon(pkmn, level = 1, see_form = true)
  pkmn = Pokemon.new(pkmn, level) if !pkmn.is_a?(Pokemon)
  $Trainer.party.push(pkmn); true
end
def pbAddPokemonSilent(pkmn, level = 1, see_form = true); pbAddPokemon(pkmn, level); end
module Game; def self.load(save_data); :loaded; end; end

class PokeBattle_Battle
  attr_accessor :foes, :caught_list, :result
  def initialize(foes, result, caught = []); @foes = foes; @result = result; @caughtPokemon = caught; end
  def wildBattle?; true; end
  def pbParty(_i); @foes; end
  def pbOwnedByPlayer?(_i); true; end
  def pbCommandPhase; end
  def pbEndOfBattle; end
  def pbRecordAndStoreCaughtPokemon; @caughtPokemon.clear; end
  def pbStartBattle; yield self if block_given?; pbRecordAndStoreCaughtPokemon; @result; end
end
class PokeBattle_Battler
  attr_reader :pokemon, :battle, :index
  def initialize(battle, pokemon, idx); @battle = battle; @pokemon = pokemon; @index = idx; end
  def opposes?; @index.odd?; end
  def pbFaint(show = true); @pokemon.hp = 0; :fainted; end
end

load File.join(GAME, "DualScreenExport.rb")
load File.join(SHARED, "DualScreenBattle.rb")
load File.join(GAME, "DualScreenCheats.rb")
load File.join(SHARED, "DualScreenField.rb")
load File.join(SHARED, "DualScreenTrack.rb")
module DualScreenExport; def self.idle?; true; end; end
def jread(f); DualScreenCheats.parse_json(File.read("DualScreen/" + f)); end
def frames(n); n.times { DualScreenTrack.update }; end

# dex.json
frames(1)
check "dex built over several frames", !File.exist?("DualScreen/dex.json")
frames(12)
d = jread("dex.json")
b = d["species"]["BULBASAUR"]
check "dex sig first in file", File.read("DualScreen/dex.json")[0, 20].start_with?('{"sig":"1-')
check "dex base stats", b["s"] == [45, 49, 49, 65, 65, 45]
check "dex abilities + descriptions", b["a"] == ["OVERGROW"] && b["h"] == ["CHLOROPHYLL"] && d["abilities"]["OVERGROW"] == ["Overgrow", "Powers up Grass moves."]
check "dex evolutions", b["e"] == [["IVYSAUR", "Level", 16, nil]] && d["species"]["IVYSAUR"]["p"] == "BULBASAUR" && !b.key?("p")
check "dex learnset uses move indexes", d["moves"][b["l"][2][1]] == "VINEWHIP" && b["l"][2][0] == 7
check "dex TM names", d["tms"][b["t"][0].to_s] == "TM22"
check "dex entry text", b["c"] == "Seed" && b["d"].start_with?("A strange seed")
check "all species", d["species"].length == 203
mt = File.mtime("DualScreen/dex.json")
DualScreenTrack.instance_variable_set(:@dex_done, false)
frames(1)
check "dex cached on the next session", File.mtime("DualScreen/dex.json") == mt && DualScreenTrack.instance_variable_get(:@dex_done)

# hunt
frames(30)
h = jread("hunt.json")
check "hunt.json written with odds", h["total"] == 0 && h["odds"]["chance"] == 16 && h["odds"]["charm"] == true
PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 3)], 3).pbStartBattle
PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 4)], 1).pbStartBattle
h = jread("hunt.json")
check "encounters counted", h["total"] == 2 && h["enc"]["PIDGEY"] == 2 && h["last"]["sp"] == "PIDGEY"
check "number battled boost exported", h["odds"]["nb"]["PIDGEY"] == [2, 20]
check "speed untouched without shiny", $GameSpeed == 3
PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 5, true)], 3).pbStartBattle
h = jread("hunt.json")
check "shiny logged", h["shinies"].length == 1 && h["shinies"][0]["enc"] == 3 && h["shinies"][0]["map"] == "Route 1"
check "shiny sets game speed to 1x", $GameSpeed == 1 && $speed_saved == 1 && h["last"]["slowed"] == true
Game.load({})
Game.load({})
check "loads counted (soft resets)", jread("hunt.json")["loads"] == 2
check "Game.load still returns", Game.load({}) == :loaded

# Nuzlocke
check "nuzlocke off by default", (frames(30); jread("nuzlocke.json")["on"] == false)
PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 3)], 3).pbStartBattle
DualScreenCheats.run({ "op" => "nuzlocke", "on" => true })
n = jread("nuzlocke.json")
check "nuzlocke on via command", n["on"] == true && n["save"] == "Red-4242" && n["areas"] == {}
# first encounter on Route 1: ran away
PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 3)], 3).pbStartBattle
# second one: caught
pk = Pokemon.new(:PIDGEY, 4)
PokeBattle_Battle.new([pk], 4, [pk]).pbStartBattle
n = jread("nuzlocke.json")
a = n["areas"]["0,3,4"]
check "area keyed by town map square", a && a["name"] == "Route 1" && a["region"] == 0
check "encounters with results", a["enc"].map { |e| e["res"] } == ["ran", "caught"] && a["enc"][1]["pid"] == pk.personalID
check "caught Pokémon remembered", n["mons"][pk.personalID.to_s]["area"] == "0,3,4"
# gift in Viridian Mart = Viridian City area
$game_map.map_id = 7
pbAddPokemon(:BULBASAUR, 5)
n = jread("nuzlocke.json")
g = n["areas"]["0,3,2"]
check "gift counted for the town", g && g["name"] == "Viridian City" && g["enc"][0]["kind"] == "gift" && g["enc"][0]["res"] == "gift"
check "gift family", g["enc"][0]["fam"] == "BULBASAUR"
# cheats don't count as gifts
DualScreenCheats.instance_variable_set(:@x, 1)
module DualScreenCheats; class << self; alias __t_run __dstrack_run; def __dstrack_run(c); c["op"] == "pkmn_add" ? pbAddPokemonSilent(:IVYSAUR, 5) && "added" : __t_run(c); end; end; end
check "cheat command still runs", DualScreenCheats.run({ "op" => "pkmn_add" }) == "added"
check "cheat Pokémon is no gift", jread("nuzlocke.json")["areas"]["0,3,2"]["enc"].length == 1
# a party Pokémon faints in battle
mine = $Trainer.party[0]
bt = PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 9)], 1)
foe = PokeBattle_Battler.new(bt, bt.foes[0], 1)
foe.pbFaint
PokeBattle_Battler.new(bt, mine, 0).pbFaint
bt.pbStartBattle
n = jread("nuzlocke.json")
check "fainted = dead", n["dead"].length == 1 && n["dead"][0]["pid"] == mine.personalID && n["dead"][0]["how"] == "battle"
check "foe fainting is not a death", n["dead"].none? { |x| x["sp"] == "PIDGEY" }
# overworld HP check
$Trainer.party[1].hp = 0
frames(30)
n = jread("nuzlocke.json")
check "overworld faint detected", n["dead"].length == 2 && n["dead"][1]["how"] == "fainted"
frames(60)
check "deaths recorded once", jread("nuzlocke.json")["dead"].length == 2
# other save: its own run
$Trainer.instance_eval { def name; "Blue"; end }
frames(30)
check "other save has no run", jread("nuzlocke.json")["on"] == false && jread("nuzlocke.json")["save"] == "Blue-4242"
$Trainer.instance_eval { def name; "Red"; end }
frames(30)
check "back to the first save", jread("nuzlocke.json")["dead"].length == 2
DualScreenCheats.run({ "op" => "nuzlocke", "reset" => true })
check "reset", jread("nuzlocke.json")["areas"] == {} && jread("nuzlocke.json")["on"]
# Infinite Fusion: private family methods, fusions with two families
class GameData::Species
  attr_accessor :body_pokemon, :head_pokemon
  def id_number; DATA.keys.index(@id) + 1; end
end
fused = GameData::Species.new(:B2H3, [], nil)
fused.body_pokemon = GameData::Species.get(:IVYSAUR); fused.head_pokemon = GameData::Species.get(:PIDGEY)
def fused.name; "Ivygey"; end
GameData::Species::DATA[:B2H3] = fused
check "family", DualScreenTrack.family(:IVYSAUR) == "BULBASAUR"
GameData::Species.send(:private, :get_baby_species, :get_previous_species)
check "family with private methods", DualScreenTrack.family(:IVYSAUR) == "BULBASAUR" && DualScreenTrack.family(:PIDGEY) == "PIDGEY"
check "family of a fusion", DualScreenTrack.family(:B2H3) == "B1H3"
check "dex still knows the previous stage", DualScreenTrack.dex_entry(GameData::Species.get(:IVYSAUR), {})["p"] == "BULBASAUR"
def DualScreenExport.pokemon_icon(pk); "head of #{pk.species}"; end
fe = DualScreenTrack.mon_entry(Pokemon.new(:B2H3, 9), "wild")
check "fusion entry has its name and icon", fe["spn"] == "Ivygey" && fe["icon"] == "head of B2H3" && fe["fam"] == "B1H3"
DualScreenExport.singleton_class.send(:remove_method, :pokemon_icon)
check "others have no extra name", !DualScreenTrack.mon_entry(Pokemon.new(:PIDGEY, 9), "wild").key?("spn")
GameData::Species.send(:public, :get_baby_species, :get_previous_species)
# only base species when the plugin knows how many there are
def DualScreenExport.nb_pokemon; 3; end
check "dex without fusions", DualScreenTrack.dex_lists[1].map(&:id) == [:BULBASAUR, :IVYSAUR, :PIDGEY]
DualScreenExport.singleton_class.send(:remove_method, :nb_pokemon)
# memory survives a restart
DualScreenTrack.instance_variable_set(:@data, nil)
check "track.dat reloads", DualScreenTrack.data["hunt"]["loads"] == 3 && DualScreenTrack.data["nuz"]["Red-4242"]["on"]
# a failing tracker never breaks the battle
DualScreenTrack.instance_variable_set(:@data, :broken)
check "battle survives tracker errors", PokeBattle_Battle.new([Pokemon.new(:PIDGEY, 3)], 3).pbStartBattle == 3
puts "ALL OK"
