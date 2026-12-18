# Stub test for DualScreenProgress (region guide) outside the game.
# Run with:  java -jar jruby.jar tools/test_progress.rb   (or MRI ruby)
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
Dir.chdir(Dir.mktmpdir)

# --- minimal RMXP data classes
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
  6 => ev(6, "Shopkeeper", [RPG::Event::Page.new([cmd(355, "pbReceiveItem(:POTION)")])])   # repeatable: skipped
}
DATA = { "Data/MapInfos.rxdata" => { 1 => RPG::MapInfo.new("Viridian City"), 2 => RPG::MapInfo.new("Empty") },
         "Data/Map001.rxdata" => MAP1, "Data/Map002.rxdata" => (m = RPG::Map.new; m.events = {}; m) }
def load_data(f) = DATA.fetch(f)
def pbGetMapNameFromId(id) = DATA["Data/MapInfos.rxdata"][id].name

class Scene_Map; def update; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; EventHandler.new; end; def self.onMapChange=(v); end; end
module PluginManager; def self.runPlugins; end; end
load File.join(GAME, "DualScreenExport.rb")
load File.join(GAME, "DualScreenProgress.rb")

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
raise "kinds #{kinds}" unless kinds == { 1 => "trainer", 2 => "item", 3 => "static", 4 => "tutor" }
raise "label" unless ix.include?('"l":"Youngster Joey"') && ix.include?('"l":"Mewtwo Lv 50"') && ix.include?('"l":"Tutor: Snore"')

def prog
  DualScreenProgress.force
  DualScreenProgress.instance_variable_set(:@frame, DualScreenProgress::CHECK_EVERY - 1)
  DualScreenProgress.update
  s = File.read("DualScreen/progress.json")
  { open: s[/"open":\{"1":\[([\d,]*)\]/, 1], gated: s[/"gated":\{([^}]*)\}/, 1], visited: s[/"visited":\[([\d,]*)\]/, 1] }
end
p1 = prog
raise "open #{p1}" unless p1[:open] == "1,2,4" && p1[:gated] == "" && p1[:visited] == "1"
$game_self_switches[[1, 1, "A"]] = true          # beat Joey
$game_switches[9] = true                           # story: Mewtwo appears
p2 = prog
raise "after #{p2}" unless p2[:open] == "2,3,4" && p2[:gated] == '"1":[3]'

# cached: a second start reads the cache instead of the maps
DATA.delete("Data/Map001.rxdata")
DualScreenProgress.instance_variable_set(:@queue, nil)
DualScreenProgress.instance_variable_set(:@built, false)
DualScreenProgress.update
raise "cache" unless DualScreenProgress.instance_variable_get(:@built) && DualScreenProgress.instance_variable_get(:@maps)[1]["ev"].size == 4
puts "ALL OK"
