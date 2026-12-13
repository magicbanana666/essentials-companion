# Smoke test for game/infinitefusion/DualScreenCompanion.rb outside the game,
# with small stubs for the Infinite Fusion / Essentials classes it uses.
# Run with:  java -jar jruby.jar tools/test_if_plugin.rb   (or MRI ruby)
require "tmpdir"
require "json"
PLUGIN = File.expand_path("../game/infinitefusion/DualScreenCompanion.rb", __dir__)
Dir.chdir(Dir.mktmpdir)   # the plugin writes DualScreen/boot.txt on load

#-------------------------------------------------------------------------------
# Stubs
#-------------------------------------------------------------------------------
module Settings
  NB_POKEMON = 582
  ZAPMOLCUNO_NB = 999999
  GAME_ID = :IF_KANTO
end

module GameData
  class Species
    attr_reader :id, :id_number, :species, :form, :type1, :type2, :evolutions, :moves, :tutor_moves, :egg_moves
    DATA = {}
    def initialize(id, num, t1, t2 = nil, evos = [])
      @id = id; @id_number = num; @species = id; @form = 0; @type1 = t1; @type2 = t2 || t1
      @evolutions = evos; @moves = [[1, :TACKLE]]; @tutor_moves = []; @egg_moves = []
    end
    def name; @id.to_s.capitalize; end
    def form_name; nil; end
    def growth_rate; :Medium; end
    def get_evolutions(_x = false); @evolutions; end
    def self.register(sp); DATA[sp.id] = DATA[sp.id_number] = sp; end
    def self.get(o)
      return o if o.is_a?(Species)
      o = o.to_sym if o.is_a?(String)
      return FusedSpecies.new(o) if o.to_s =~ /\AB\d+H\d+\z/
      DATA[o] || DATA[:PIKACHU]
    end
    def self.try_get(o); get(o); end
    def self.exists?(o); true; end   # like IF: unknown ids give PIKACHU
    def self.each; DATA.each { |k, v| yield v if k.is_a?(Symbol) }; end
    def self.icon_filename(sp, form = nil, gender = 0, shiny = false)
      "Graphics/Pokemon/Icons#{shiny ? ' shiny' : ''}/#{sp}#{form ? "_#{form}" : ''}.png"
    end
    def self.icon_filename_from_pokemon(pk); pk.egg? ? "Graphics/Icons/iconEgg.png" : icon_filename(pk.species); end
  end
  class FusedSpecies < Species
    attr_reader :head_pokemon, :body_pokemon
    def initialize(id)
      b, h = id.to_s.scan(/\d+/).map(&:to_i)
      @body_pokemon = Species.get(b); @head_pokemon = Species.get(h)
      super(id, b * 582 + h, @head_pokemon.type1, @body_pokemon.type1)
    end
    def name; @head_pokemon.name[0, 3] + @body_pokemon.name[3..-1].to_s; end
  end
  [[:BULBASAUR, 1, :GRASS, :POISON, [[:IVYSAUR, :Level, 16]]], [:IVYSAUR, 2, :GRASS, :POISON, []],
   [:CHARMANDER, 4, :FIRE, nil, []], [:PIDGEY, 16, :NORMAL, :FLYING, []], [:PIKACHU, 25, :ELECTRIC, nil, []]].each do |a|
    Species.register(Species.new(a[0], a[1], a[2], a[3], a[4]))
  end
  class Evolution
    Ev = Struct.new(:parameter, :minimum_level, :level_up_proc, :use_item_proc, :on_trade_proc) do
      def call_level_up(pk, p); pk.level >= p; end
    end
    def self.get(_m); Ev.new(nil, 0, proc {}, nil, nil); end
  end
  class Encounter
    attr_reader :map, :version, :types
    def initialize(m, t); @map = m; @version = 0; @types = t; end
    def self.each
      yield new(8, { :Land => [[20, :PIDGEY, 3, 5], [10, :B4H1, 5, 5]], :Land1 => [[5, :BULBASAUR, 2, 2]] })
    end
  end
  class MapMetadata
    S = Struct.new(:id, :town_map_position, :town_map_size)
    def self.each; yield S.new(8, [0, 31, 13], nil); end
    def self.try_get(id); id == 8 ? S.new(8, [0, 31, 13], nil) : nil; end
  end
  class Move
    S = Struct.new(:id, :name, :type, :category, :base_damage, :accuracy, :total_pp, :description)
    def self.get(id); S.new(id, id.to_s, :NORMAL, 0, 40, 100, 35, "desc"); end
    def self.each; yield get(:TACKLE); end
    def self.exists?(id); id == :TACKLE; end
  end
  class Item
    S = Struct.new(:id, :name, :pocket)
    def self.get(id); S.new(id, id.to_s.capitalize, 1); end
    def self.exists?(id); [:POTION, :FIRESTONE].include?(id); end
    def self.each; yield get(:POTION); end
    def self.icon_filename(id); "Graphics/Items/#{id}.png"; end
  end
  class Nature
    S = Struct.new(:id, :name, :stat_changes)
    def self.each; yield S.new(:HARDY, "Hardy", []); end
  end
  class Ability; def self.get(id); Struct.new(:name).new(id.to_s); end; end
  class GrowthRate
    def self.max_level; 100; end
    def self.get(_x); new; end
    def minimum_exp_for_level(l); l ** 3; end
  end
  class Type
    S = Struct.new(:id, :pseudo_type)
    def self.each; [:FIRE, :WATER, :GRASS].each { |t| yield S.new(t, false) }; end
    def self.get(t); S.new(t, false); end
  end
end

module Effectiveness
  NORMAL_EFFECTIVE = 8
  def self.calculate(a, *d); a == :FIRE && d.include?(:GRASS) ? 16 : 8; end
end
module MessageTypes; RegionNames = 1; PlaceNames = 2; PlaceDescriptions = 3; end
def pbGetMessage(*_a); "Kanto"; end
def pbGetMessageFromHash(_t, s); s; end
def nil_or_empty?(s); s.nil? || s.to_s.empty?; end
def pbGetMapNameFromId(id); "Map #{id}"; end
def pbResolveBitmap(p); p.end_with?(".png") ? p : p + ".png"; end
def pbLoadTownMapData; [[nil, "map/map.png", [[31, 13, "Pallet Town", "", 42, 1, 1, nil]]]]; end
def pbGetTimeNow; Time.now; end
def isPostgame?; false; end
module PBDayNight; def self.isNight?(*_a); false; end; end

class Pokemon
  attr_accessor :species, :level, :hp, :status, :name, :exp, :moves, :item_id, :personalID, :happiness, :iv, :ev
  attr_accessor :spriteform_head, :spriteform_body, :head_shiny, :body_shiny, :gender, :nature, :ability_index
  M = Struct.new(:id, :name, :type, :category, :pp, :total_pp)
  def initialize(sp, lvl)
    @species = sp; @level = lvl; @hp = 20; @name = sp.to_s; @exp = lvl ** 3; @moves = [M.new(:TACKLE, "Tackle", :NORMAL, 0, 30, 35)]
    @personalID = rand(1 << 30); @iv = Hash.new(10); @ev = Hash.new(0); @happiness = 70; @shiny = false; @gender = 0
  end
  def species_data; GameData::Species.get(@species); end
  def egg?; false; end
  def totalhp; 20; end
  %w[attack defense spatk spdef speed].each { |s| define_method(s) { 10 } }
  def type1; species_data.type1; end
  def type2; species_data.type2; end
  def ability; nil; end
  def growth_rate; GameData::GrowthRate.new; end
  def shiny?; @shiny; end
  def shiny=(v); @shiny = v; end
  def hasItem?(_i); false; end
  def heal; @hp = totalhp; end
  def calc_stats; end
  def getAbilityList; [[:OVERGROW, 0]]; end
  def nature_id; :HARDY; end
  def form; 0; end
end

class Player
  Dex = Struct.new(:x) do
    def owned?(_s); true; end
    def seen?(_s); true; end
  end
  attr_accessor :party, :money, :name, :badges, :last_visited_town_map_location
  attr_reader :pokedex
  def initialize
    @party = [Pokemon.new(:BULBASAUR, 20), Pokemon.new(:B4H1, 30)]
    @money = 500; @name = "Red"; @badges = [true, false]
    @pokedex = Dex.new(0)
    ss = Array.new(584, false); ss[1] = true; ss[4] = true
    os = Array.new(584, false); os[1] = true
    @pokedex.instance_variable_set(:@seen_standard, ss)
    @pokedex.instance_variable_set(:@owned_standard, os)
  end
  def badge_count; @badges.count(true); end
  def owned?(_s); true; end
  def party_full?; @party.length >= 6; end
end

class PokemonBag
  attr_reader :pockets
  def self.pocketNames; ["", "Items"]; end
  def initialize; @pockets = [[], [[:POTION, 3]]]; end
  def pbStoreItem(id, q); @pockets[1].push([id, q]); true; end
  def pbHasItem?(_i); false; end
end
class PokemonGlobalMetadata; attr_accessor :surfing, :repel, :encounter_version; end
class PokemonEncounters
  def getEncounterMode; GameData::Encounter; end
  def find_valid_encounter_type_for_time(b, _t); b == :Land ? :Land : nil; end
  def choose_wild_pokemon(*_a); [:PIDGEY, 5]; end
end
def pbGenerateWildPokemon(sp, lvl, _r = false); Pokemon.new(sp, lvl); end
def pbAddPokemonSilent(pk); $Trainer.party.push(pk); true; end
def pbSEPlay(*_a); end

module Graphics
  @fc = 0
  def self.update; @fc += 1; end
  def self.frame_count; @fc; end
  def self.frame_rate; 40; end
end
class Scene_Map; def update; end; end
class PokeBattle_Battle; def pbCommandPhase; :orig_cmd; end; def pbEndOfBattle; :orig_end; end; end
class EventHandler; def +(_p); self; end; end
module Events; def self.onMapChange; EventHandler.new; end; def self.onMapChange=(_v); end; end
module PluginManager; def self.runPlugins; :ran; end; end
SPEEDUP_STAGES = [1, 2, 3]
$GameSpeed = 0
class PokemonSystem; attr_accessor :speedup; end

GamePlayer = Struct.new(:x, :y, :through) do
  def moving?; false; end
end
GameMap = Struct.new(:map_id, :width, :height, :name)

#-------------------------------------------------------------------------------
load PLUGIN
raise "boot.txt" unless File.exist?("DualScreen/boot.txt")

$Trainer = Player.new
$PokemonBag = PokemonBag.new
$PokemonGlobal = PokemonGlobalMetadata.new
$PokemonGlobal.repel = 0; $PokemonGlobal.encounter_version = 0
$PokemonEncounters = PokemonEncounters.new
$PokemonSystem = PokemonSystem.new; $PokemonSystem.speedup = 0
$game_map = GameMap.new(8, 20, 20, "Route 1")
$game_player = GamePlayer.new(3, 4, false)

# hooks
raise "cmd hook" unless PokeBattle_Battle.new.pbCommandPhase == :orig_cmd
raise "runPlugins" unless PluginManager.runPlugins == :ran

# exports (called directly so errors surface)
DualScreenExport.export_static
DualScreenExport.export_state
st = JSON.parse(File.read("DualScreen/static.json", encoding: "UTF-8"))
s  = JSON.parse(File.read("DualScreen/state.json", encoding: "UTF-8"))
[st, s].each do |h|
  raise "game_id" unless h["game_id"] == "infinitefusion" && h["game"] == "Pokémon Infinite Fusion"
  raise "features" unless h["features"].include?("route") && !h["features"].include?("guide")
end
raise "encounters" unless st["encounters"]["8"]["types"]["Land"].length == 2
fused = st["species"]["B4H1"]
raise "fused species #{fused.inspect}" unless fused["fusion"]["head"]["id"] == "BULBASAUR" && fused["fusion"]["body"]["id"] == "CHARMANDER" &&
                                         fused["icon"] == "Graphics/Pokemon/Icons/BULBASAUR.png" && fused["types"] == ["GRASS", "FIRE"]
raise "region" unless st["regions"][0]["image"] == "Graphics/Pictures/map/map.png" && st["regions"][0]["name"] == "Kanto"
raise "party" unless s["party"].length == 2 && s["party"][1]["fusion"] && !s["party"][0].key?("fusion") && s["party"][0]["sid"] == "BULBASAUR"
raise "party evo" unless s["party"][0]["evo"][0]["to"] == "Ivysaur" && s["party"][0]["evo"][0]["ready"] == true
raise "dex" unless s["seen"] == ["BULBASAUR", "CHARMANDER"] && s["owned"] == ["BULBASAUR"]
raise "map pos" unless s["map"]["pos"] == { "region" => 0, "x" => 31, "y" => 13 }

# battle export
b = PokeBattle_Battle.new
Battler = Struct.new(:index, :name, :level, :hp, :totalhp, :status, :species, :foe, :moves) do
  def fainted?; false; end
  def pbTypes(_x); GameData::Species.get(species).then { |d| [d.type1, d.type2] }; end
  def opposes?(*_a); foe; end
  def displaySpecies; species; end
end
b.instance_variable_set(:@battlers, [Battler.new(0, "Bulb", 20, 10, 20, nil, :BULBASAUR, false, []),
                                     Battler.new(1, "Fused", 9, 10, 20, nil, :B4H1, true, [])])
DualScreenExport.battle_update(b)
s = JSON.parse(File.read("DualScreen/state.json", encoding: "UTF-8"))
raise "battle #{File.exist?('DualScreen/error.txt') && File.read('DualScreen/error.txt')}" unless s["battle"] && s["battle"]["foes"][0]["fusion"]

# commands
File.write("DualScreen/cmd.json", '[{"id":"1","op":"money","value":1234},{"id":"2","op":"item","id":"POTION","qty":2},' \
  '{"id":"3","op":"speed","value":5},{"id":"4","op":"pkmn_add","species":"MEWTWO","level":5},' \
  '{"id":"5","op":"pkmn_add","species":"PIDGEY","level":500},{"id":"6","op":"next_encounter","species":"B16H25","shiny":true},' \
  '{"id":"7","op":"repel","steps":100},{"id":"8","op":"noclip","on":true},{"id":"9","op":"heal"}]')
raise "process" unless DualScreenCheats.process_commands
r = JSON.parse(File.read("DualScreen/cmd_result.json", encoding: "UTF-8"))["results"]
ok = r.map { |x| x["ok"] }
raise "results #{r.inspect}" unless ok == [true, true, true, false, true, true, true, true, true]
raise "money" unless $Trainer.money == 1234
raise "speed #{r[2]}" unless $GameSpeed == 2 && $PokemonSystem.speedup == 1 && r[2]["msg"].include?("3x")
raise "add level clamp" unless $Trainer.party.last.level == 100
raise "repel/noclip" unless $PokemonGlobal.repel == 100 && $game_player.through
raise "force encounter" unless PokemonEncounters.new.choose_wild_pokemon == [:B16H25, 5]
raise "force shiny" unless pbGenerateWildPokemon(:PIDGEY, 3).shiny?

DualScreenCheats.export_editor
ed = JSON.parse(File.read("DualScreen/editor.json", encoding: "UTF-8"))
raise "editor" unless ed["species"].map { |x| x["id"] }.sort == %w[BULBASAUR CHARMANDER IVYSAUR PIDGEY PIKACHU]

# overworld hook runs without raising
20.times { Graphics.update; Scene_Map.new.update }
raise "errors: #{File.read('DualScreen/error.txt')}" if File.exist?("DualScreen/error.txt")
puts "ALL OK"
