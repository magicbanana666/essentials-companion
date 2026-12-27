# One map with two shops, each with a door to another city: what is in the second shop only
# counts once you have been in that city. Works on Ruby 1.8 too (JRuby 1.7 --1.8).
module GameData; end if !(RUBY_VERSION =~ /\A1\.8/)
class Scene_Map; def update; end; end
class Handlers; def +(x); self; end; end
module Events; def self.onMapChange; Handlers.new; end; def self.onMapChange=(v); end; end
module DualScreenExport; DIR = "DualScreen"; def self.log_error(e); raise e; end; end
load File.join(File.dirname(__FILE__), "..", "game", "shared", "DualScreenProgress.rb")

ROWS = ["#########",
        "#...#...#",
        "#...#...#",
        "#########"]
class Tiles; def [](x, y, z); z == 0 ? (ROWS[y][x, 1] == "#" ? 1 : 2) : 0; end; end
Tileset = Struct.new(:passages, :priorities)
Map = Struct.new(:width, :height, :data, :tileset_id, :events)
$data_tilesets = [nil, Tileset.new([0, 0x0f, 0], [5, 0, 0])]
$map = Map.new(9, 4, Tiles.new, 1, {})
def load_data(f); $map; end

P = DualScreenProgress
def marks(arrive, connected = {})
  list = [{ "x" => 1, "y" => 1 }, { "x" => 7, "y" => 1 }, { "x" => 4, "y" => 0 }]
  P.instance_variable_set(:@maps, { 5 => { "ev" => [], "im" => list } })
  P.instance_variable_set(:@arrive, { 5 => arrive })
  P.instance_variable_set(:@connected, connected)
  P.mark_rooms(5)
  list.map { |e| e["v"] }
end
def check(name, a, b); raise "FAIL #{name}: #{a.inspect}" if a != b; puts "ok  #{name}"; end

check("each shop has its own door", marks({ 10 => [[2, 2]], 20 => [[6, 2]] })[0, 2], [[10], [20]])
check("one door: nothing to mark", marks({ 10 => [[2, 2]] }), [nil, nil, nil])
check("same room from both cities", marks({ 10 => [[2, 2]], 20 => [[1, 2]] })[0], nil)
check("maps you can walk into from the side", marks({ 10 => [[2, 2]], 20 => [[6, 2]] }, { 5 => true }), [nil, nil, nil])

# a boat that only takes you after switch 5, a door with an animation page, a person to talk to first
System = Struct.new(:switches)
$data_system = System.new([nil, "s:tsOff?(\"A\")", nil, nil, nil, "Cup won"])
$game_switches = []; $game_variables = []; $game_self_switches = {}
way = lambda { |*pages| [{ "e" => 1, "pg" => pages }] }
P.instance_variable_set(:@ways, { 10 => {
  20 => way.call([nil, nil, nil, nil, nil, 0], [5, nil, nil, nil, nil, 1]),
  30 => way.call([nil, nil, nil, nil, nil, 1], [1, nil, nil, nil, nil, 0]),
  40 => way.call([nil, nil, nil, nil, nil, 0], [nil, nil, nil, nil, "A", 1]) } })
check("the boat doesn't go yet", P.shut_ways([10]), { "10" => [20] })
check("only maps you have been to", P.shut_ways([11]), {})
$game_switches[5] = true
check("the boat goes", P.shut_ways([10]), {})
puts "ALL OK"
