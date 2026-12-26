# Tests the region guide data with a fake game.
# java -jar jruby.jar tools/test_progress.rb   (normal ruby works too)
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
SHARED = File.expand_path("../game/shared", __dir__)
Dir.chdir(Dir.mktmpdir)

# bare RMXP classes
module RPG
  class MapInfo; attr_accessor :name, :parent_id; def initialize(n, p = 0); @name = n; @parent_id = p; end; end
  class Map; attr_accessor :events; end
  class EventCommand; attr_accessor :code, :parameters; def initialize(c, p); @code = c; @parameters = p; end; end
  class Event
    attr_accessor :id, :name, :x, :y, :pages
    class Page
      Cond = Struct.new(:switch1_valid, :switch2_valid, :variable_valid, :self_switch_valid,
                        :switch1_id, :switch2_id, :variable_id, :variable_value, :self_switch_ch)
      attr_accessor :condition, :list
      def initialize(list, sw: nil, ss: nil)
        @list = list
        @condition = Cond.new(!sw.nil?, false, false, !ss.nil?, sw, nil, nil, nil, ss)
      end
    end
  end
end
def ev(id, name, pages); e = RPG::Event.new; e.id = id; e.name = name; e.x = id; e.y = 1; e.pages = pages; e; end
def cmd(c, *p) = RPG::EventCommand.new(c, p)
SELF_A = cmd(123, "A", 0)
MAP1 = RPG::Map.new
MAP1.events = {
  1 => ev(1, "Trainer(3)", [RPG::Event::Page.new([cmd(111, 12, 'pbTrainerBattle(PBTrainers::YOUNGSTER,"Joey",_I("Hey, nice."),false,0)'), SELF_A]),
                            RPG::Event::Page.new([], ss: "A")]),
  2 => ev(2, "Item", [RPG::Event::Page.new([cmd(111, 12, "pbItemBall(:POTION)"), SELF_A]), RPG::Event::Page.new([], ss: "A")]),
  3 => ev(3, "Pokemon", [RPG::Event::Page.new([]), RPG::Event::Page.new([cmd(355, "pbWildBattle(:MEWTWO,50)"), cmd(121, 9, 9, 1)], sw: 9)]),
  4 => ev(4, "Move Tutor", [RPG::Event::Page.new([cmd(111, 12, "pbMoveTutorChoose(PBMoves::SNORE)")])]),
  5 => ev(5, "Lottery", [RPG::Event::Page.new([cmd(111, 12, "pbReceiveItem(:MASTERBALL)"), SELF_A])]),
  7 => ev(7, "Gym Leader", [RPG::Event::Page.new([cmd(111, 12, 'pbTrainerBattle(PBTrainers::LEADER,"Brock",_I("Hm."),false,0)'), cmd(355, "pbReceiveItem(:TM80)"), SELF_A]),
                            RPG::Event::Page.new([], ss: "A")]),
  8 => ev(8, "Old man", [RPG::Event::Page.new([cmd(355, "Kernel.pbReceiveItem(PBItems::OLDROD)"), cmd(121, 20, 20, 0)]),
                         RPG::Event::Page.new([], sw: 20), RPG::Event::Page.new([], sw: 21)]),   # 20 = got it, 21 = story moved on
  6 => ev(6, "Shopkeeper", [RPG::Event::Page.new([cmd(355, "pbReceiveItem(:POTION)")])])   # repeatable: skipped
}
GYM = 'pbTrainerBattle(:LEADER_Misty,"Misty",_I("Splash"),false,2)'
MAP2 = RPG::Map.new
MAP2.events = {
  1 => ev(1, "Misty", [RPG::Event::Page.new([cmd(111, 12, GYM), cmd(355, "$Trainer.badges[0]=true"), SELF_A]),
                       RPG::Event::Page.new([cmd(111, 12, GYM), cmd(355, "$Trainer.badges[0]=true")], ss: "A")]),   # same fight: one boss
  2 => ev(2, "Exit", [RPG::Event::Page.new([cmd(201, 0, 1, 5, 5, 0, 0), cmd(201, 1, 40, 1, 1, 0, 0)])]),            # 40 = variable, no fixed target
  3 => ev(3, "Elite", [RPG::Event::Page.new([cmd(355, 'pbDoubleTrainerBattle(:ELITEFOUR_A,"Lorelei",0,"x",:ELITEFOUR_B,"Bruno",0,"y")'), SELF_A])])
}
DATA = { "Data/MapInfos.rxdata" => { 1 => RPG::MapInfo.new("Viridian City"), 2 => RPG::MapInfo.new("Cerulean Gym"), 3 => RPG::MapInfo.new("Empty") },
         "Data/Map001.rxdata" => MAP1, "Data/Map002.rxdata" => MAP2,
         "Data/Map003.rxdata" => (m = RPG::Map.new; m.events = {}; m),
         "Data/map_connections.dat" => [[1, "N", 0, 3, "S", 0]] }
module GameData
  class Trainer
    T = Struct.new(:pokemon)
    TEAMS = { [:LEADER_Misty, "Misty", 2] => [[:STARYU, 18], [:STARMIE, 21]], [:LEADER, "Brock", 0] => [[:ONIX, 14]],
              [:ELITEFOUR_A, "Lorelei", 0] => [[:STARMIE, 54]], [:ELITEFOUR_B, "Bruno", 0] => [[:ONIX, 53]],
              [:YOUNGSTER, "Joey", 0] => [[:STARYU, 4]] }
    def self.try_get(t, n, v); (x = TEAMS[[t, n, v]]) && T.new(x.map { |s, l| { species: s, level: l } }); end
  end
  class Species
    X = Struct.new(:id, :name, :type1, :type2)
    ALL = { STARYU: X.new(:STARYU, "Staryu", :WATER, :WATER), STARMIE: X.new(:STARMIE, "Starmie", :WATER, :PSYCHIC), ONIX: X.new(:ONIX, "Onix", :ROCK, :GROUND) }
    def self.get(s); ALL.fetch(s); end
    def self.icon_filename(s); "Graphics/Pokemon/Icons/#{s}"; end
  end
  class Item
    X = Struct.new(:id, :name, :pocket, :move) { def is_machine?; pocket == 4; end; def is_key_item?; pocket == 8; end; def is_mega_stone?; false; end }
    ALL = [X.new(:TM80, "TM80", 4, :ROCKSLIDE), X.new(:OLDROD, "Old Rod", 8, nil), X.new(:POTION, "Potion", 2, nil), X.new(:MASTERBALL, "Master Ball", 3, nil)]
    def self.try_get(i); ALL.find { |x| x.id == i }; end
    def self.get(i); try_get(i) or raise "no #{i}"; end
  end
end
class Bag; attr_reader :h; def initialize; @h = Hash.new(0); end; def pbQuantity(i); @h[i]; end; def pockets; [@h.keys]; end; end
$PokemonBag = Bag.new
def load_data(f) = DATA.fetch(f)
def pbGetMapNameFromId(id) = DATA["Data/MapInfos.rxdata"][id].name

class Scene_Map; def update; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; EventHandler.new; end; def self.onMapChange=(v); end; end
module PluginManager; def self.runPlugins; end; end
load File.join(GAME, "DualScreenExport.rb")
load File.join(SHARED, "DualScreenBattle.rb")
load File.join(SHARED, "DualScreenProgress.rb")

class Store; def initialize; @d = {}; end; def [](k) = @d[k]; def []=(k, v); @d[k] = v; end; end
$game_switches = Store.new; $game_variables = Store.new; $game_self_switches = Store.new
$data_system = Struct.new(:switches).new([])
$game_map = Struct.new(:map_id).new(1); $game_player = Object.new
$Trainer = Struct.new(:name, :id).new("Red", 7)
$PokemonGlobal = Struct.new(:visitedMaps).new([nil, true])
module DualScreenExport; def self.idle? = true; end

200.times { DualScreenProgress.update }
raise "not built" unless DualScreenProgress.instance_variable_get(:@built)
ix = File.read("DualScreen/progress_index.json")
evs = DualScreenProgress.instance_variable_get(:@maps)[1]["ev"]
kinds = evs.map { |e| [e["e"], e["k"]] }.to_h
raise "kinds #{kinds}" unless kinds == { 1 => "trainer", 2 => "item", 3 => "static", 4 => "tutor", 7 => "trainer", 8 => "giftitem" }
raise "label" unless ix.include?('"l":"Youngster Joey"') && ix.include?('"l":"Mewtwo Lv 50"') && ix.include?('"l":"Tutor: Snore"')

raise "plain team" unless ix.include?('"team":[["Staryu",4]]')
bosses = DualScreenProgress.instance_variable_get(:@bosses)
raise "bosses #{bosses}" unless bosses == [
  { "b" => "leader", "n" => 0, "map" => 2, "who" => "Misty", "fights" => [{ "l" => "Misty", "team" =>
    [["Staryu", 18, ["WATER"], "Graphics/Pokemon/Icons/STARYU"], ["Starmie", 21, ["WATER", "PSYCHIC"], "Graphics/Pokemon/Icons/STARMIE"]] }] },
  { "b" => "elite", "n" => nil, "map" => 2, "who" => "Lorelei & Bruno", "fights" => [
    { "l" => "Lorelei", "team" => [["Starmie", 54, ["WATER", "PSYCHIC"], "Graphics/Pokemon/Icons/STARMIE"]] },
    { "l" => "Bruno", "team" => [["Onix", 53, ["ROCK", "GROUND"], "Graphics/Pokemon/Icons/ONIX"]] }] }]
raise "bosses in the index" unless ix.include?('"bosses":[{"b":"leader","n":0,"map":2,') && !ix.include?('"l":"Brock","team"')
raise "links" unless ix.include?('"links":{"1":[3],"3":[1],"2":[1]}')

def prog
  DualScreenProgress.force
  DualScreenProgress.instance_variable_set(:@frame, DualScreenProgress::CHECK_EVERY - 1)
  DualScreenProgress.update
  s = File.read("DualScreen/progress.json")
  { open: s[/"open":\{"1":\[([\d,]*)\]/, 1], gated: s[/"gated":\{([^}]*)\}/, 1], visited: s[/"visited":\[([\d,]*)\]/, 1] }
end
p1 = prog
raise "open #{p1}" unless p1[:open] == "1,2,4,7,8" && p1[:gated] == "" && p1[:visited] == "1"
$game_self_switches[[1, 1, "A"]] = true          # beat Joey
$game_switches[9] = true                           # story: Mewtwo appears
p2 = prog
raise "after #{p2}" unless p2[:open] == "2,3,4,7,8" && p2[:gated] == '"1":[3]'

def imp; prog; File.read("DualScreen/progress.json")[/"imp":(.*)\}\s*\z/m, 1]; end
im = DualScreenProgress.instance_variable_get(:@maps)[1]["im"]
raise "important #{im}" unless im.map { |e| [e["e"], e["it"], e["c"], e["l"], e["vs"]] } == [[7, "TM80", "tm", "TM80 Rockslide", 1], [8, "OLDROD", "key", "Old Rod", nil]]
raise "both open: #{imp}" unless imp == '{"open":{"1":[0,1]},"gone":{},"have":[]}'
$PokemonBag.h[:TM80] = 1
raise "in the bag: #{imp}" unless imp == '{"open":{"1":[0,1]},"gone":{},"have":["TM80"]}'
$game_self_switches[[1, 7, "A"]] = true; $game_switches[20] = true
raise "both taken: #{imp}" unless imp == '{"open":{},"gone":{},"have":[]}'
$game_switches[21] = true; $game_switches[20] = false
raise "too late: #{imp}" unless imp == '{"open":{},"gone":{"1":[1]},"have":[]}'
raise "index for the page" unless ix.include?('"im":[{"e":7,') && !ix.include?('"set"')

# the second start uses the cache
DATA.delete("Data/Map001.rxdata")
DualScreenProgress.instance_variable_set(:@queue, nil)
DualScreenProgress.instance_variable_set(:@built, false)
DualScreenProgress.update
raise "cache" unless DualScreenProgress.instance_variable_get(:@built) && DualScreenProgress.instance_variable_get(:@maps)[1]["ev"].size == 6
raise "cached links and bosses" unless DualScreenProgress.instance_variable_get(:@links)[2] == [1] && DualScreenProgress.instance_variable_get(:@bosses).size == 2
puts "ALL OK"
