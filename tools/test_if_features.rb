# The shared plugins (battle, field) on top of the Infinite Fusion plugin, in the order the
# game loads them. Uses the fake game of test_if_plugin.rb.
# java -jar jruby.jar tools/test_if_features.rb   (normal ruby works too)
SHARED = File.expand_path("../game/shared", __dir__)
eval(File.read(File.join(__dir__, "test_if_plugin.rb"), encoding: "UTF-8").delete("\r").split(/^load PLUGIN$/)[0],
     TOPLEVEL_BINDING, File.join(__dir__, "test_if_plugin.rb"))

def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

# a bit more fake game
module Settings
  LEVEL_CAPS_KANTO = [12, 22, 26]
end
SWITCH_CANNOT_CATCH_POKEMON = 1
def _INTL(s, *a); a.each_with_index { |x, i| s = s.gsub("{#{i + 1}}", x.to_s) }; s; end
def getCurrentLevelCap; 22; end
def should_spawn_overworld_pokemon?; true; end
def pbCaptureCalc(_pk, _rate, _ball); 1; end
class GameData::GrowthRate
  def add_exp(a, b); a + b; end
end
module GameData
  class Item
    ALL = [[:POTION, 2], [:DEBUGCANDY, 2], [:POKEBALL, 3], [:TM01, 4], [:TM00, 4], [:HM01, 4], [:BICYCLE, 8],
           [:DEBUGGER, 8], [:SSTICKET, 8], [:EXPALL, 8], [:INFINITESPLICERS, 8]]
    def self.get(id); S.new(id, id.to_s.capitalize, (ALL.assoc(id) || [id, 1])[1]); end
    def self.each; ALL.each { |a| yield get(a[0]) }; end
    def self.exists?(id); !ALL.assoc(id).nil?; end
    class S
      def is_machine?; id.to_s =~ /\A[TH]M/ ? true : false; end
      def move; is_machine? ? :TACKLE : nil; end
      def can_hold?; pocket != 8; end
      def field_use; 0; end
      def battle_use; 0; end
      def is_key_item?; pocket == 8; end
    end
  end
end
class PokemonBag
  def initialize; @pockets = Array.new(9) { [] }; end
  def pbStoreItem(id, q = 1); @pockets[GameData::Item.get(id).pocket].push([id, q]); true; end
  def pbCanStore?(*_a); true; end
  def pbQuantity(id); @pockets.flatten(1).select { |s| s[0] == id }.sum { |s| s[1] }; end
  def pbHasItem?(id); pbQuantity(id) > 0; end
  def ids; @pockets.flatten(1).map { |s| s[0] }; end
end
class PokemonEncounters; def encounter_triggered?(*_a); true; end; end
class PokeBattle_Battle
  attr_accessor :battlers
  def pbRandom(n); n / 2; end
  def pbCaptureCalc(*_a); 0; end
  def pbStartBattleSendOut(*_a); end
  def pbGainExpOne(*_a); end
end
class PokeBattle_Move; def pbIsCritical?(*_a); true; end; end
class Storage
  attr_accessor :currentBox, :party
  Box = Struct.new(:name)
  def initialize; @currentBox = 0; @box = [Pokemon.new(:PIDGEY, 5)]; @party = []; end
  def maxBoxes; 1; end
  def maxPokemon(_b); 30; end
  def [](_b, i = nil); i ? @box[i] : Box.new("Box 1"); end
end
class PokemonStorageScene
  attr_accessor :in_menu
  def pbStartBox(screen, _cmd, _animate = true); @screen = screen; @storage = $PokemonStorage; pbUpdateOverlay(0); end
  def pbUpdateOverlay(_sel, _party = nil); end
  def pbShowCommands(*_a); 25.times { update }; @in_menu = File.exist?("DualScreen/cmd.json"); 0; end
  def pbCloseBox; end
  def pbHardRefresh; end
  def update; Graphics.update; end
end

# the battle file comes first here, without a companion to hook into
load File.join(SHARED, "DualScreenBattle.rb")
load PLUGIN
DE = DualScreenExport; DC = DualScreenCheats
check("features without the field file", !DE.features.include?("field") && DE.features.include?("battleinfo"))
load File.join(SHARED, "DualScreenField.rb")
check("features with it", %w[home badges battleinfo field].all? { |f| DE.features.include?(f) } &&
                          (DE.features & %w[guide widescreen progress dex]).empty?)

$Trainer = Player.new; $PokemonBag = PokemonBag.new; $PokemonStorage = Storage.new
$PokemonGlobal = PokemonGlobalMetadata.new; $PokemonGlobal.repel = 7; $PokemonGlobal.encounter_version = 0
$PokemonEncounters = PokemonEncounters.new; $PokemonSystem = PokemonSystem.new
$game_map = GameMap.new(8, 20, 20, "Route 1"); $game_player = GamePlayer.new(3, 4, false)
$game_switches = {}
run = ->(c) { DC.run(c) }
err = ->(c) { begin DC.run(c); nil; rescue => e; e.message; end }

pl = DE.player_info
check("player info", pl["repel"] == 7 && pl["cap"] == 22 && pl["playtime"].is_a?(Integer))
bs = DE.badge_sheet
check("badges", bs["image"].include?("icon_badges") && bs["count"] == 8 && bs["caps"] == [12, 22, 26])

# battle hooks work although the file came before the companion
btl = PokeBattle_Battle.new; mv = PokeBattle_Move.new
check("normal random", btl.pbRandom(16) == 8 && mv.pbIsCritical?)
DualScreenBattle.instance_variable_set(:@roll, :max)
check("fixed random", btl.pbRandom(16) == 15 && !mv.pbIsCritical?)
DualScreenBattle.instance_variable_set(:@roll, nil)

# wild pin with a fusion, weather tables count as the normal one
run.("op" => "wild_pin", "species" => "B4H1", "method" => "LandRain", "min" => 4, "max" => 4)
check("pin", $PokemonEncounters.choose_wild_pokemon(:Land) == [:B4H1, 4] && $PokemonEncounters.choose_wild_pokemon(:Water) == [:PIDGEY, 5])
check("pin unknown", err.("op" => "wild_pin", "species" => "MISSINGNO", "method" => "Land") == "Unknown species")
run.("op" => "wild_pin")
check("pin off", $PokemonEncounters.choose_wild_pokemon(:Land) == [:PIDGEY, 5])

# item groups
run.("op" => "give_group", "group" => "tms", "qty" => 1)
check("TMs and HMs", $PokemonBag.ids == [:TM01, :HM01])
run.("op" => "give_group", "group" => "medicine", "qty" => 5)
check("no debug items", !$PokemonBag.ids.include?(:DEBUGCANDY) && $PokemonBag.ids.include?(:POTION))
$PokemonBag.pockets[8].push([:EXPALLOFF, 1])
run.("op" => "give_group", "group" => "key", "qty" => 1)
check("key items", ($PokemonBag.ids & [:BICYCLE, :INFINITESPLICERS]).length == 2 && ($PokemonBag.ids & [:EXPALL, :DEBUGGER, :SSTICKET]).empty?)
check("HMs stay", err.("op" => "clean_tms") && $PokemonBag.ids.include?(:HM01))
check("unknown command", err.("op" => "bogus") == "Unknown command bogus")

# encounters and catching, also Hoenn's own functions
run.("op" => "encounters", "on" => false)
check("encounters off", !$PokemonEncounters.encounter_triggered?(:Land) && !should_spawn_overworld_pokemon?)
run.("op" => "encounters", "on" => true)
check("encounters on", $PokemonEncounters.encounter_triggered?(:Land) && should_spawn_overworld_pokemon?)
run.("op" => "catch_all", "on" => true)
check("catch all", btl.pbCaptureCalc == 4 && pbCaptureCalc(nil, 3, :POKEBALL) == 4)
run.("op" => "catch_all", "on" => false)
check("normal catching", btl.pbCaptureCalc == 0 && pbCaptureCalc(nil, 3, :POKEBALL) == 1)

# bag commands wait while the box shows a menu, "open PC" is answered
scene = PokemonStorageScene.new
scene.pbStartBox(nil, 0)
10.times { scene.update }
DualScreenPC.flush
pc = JSON.parse(File.read("DualScreen/pc.json", encoding: "UTF-8"))
check("pc.json", pc["open"] && pc["mons"].length == 30 && pc["mons"][0]["name"] == "PIDGEY")
File.write("DualScreen/cmd.json", '[{"id":"1","op":"pc_open"}]')
scene.pbShowCommands("", [])
check("menu keeps commands waiting", scene.in_menu)
25.times { scene.update }
r = JSON.parse(File.read("DualScreen/cmd_result.json", encoding: "UTF-8"))["results"]
check("already open", !File.exist?("DualScreen/cmd.json") && r[0]["msg"] == "The PC is already open")
scene.pbCloseBox
check("closed", !DualScreenPC.open?)

raise "errors: #{File.read('DualScreen/error.txt')}" if File.exist?("DualScreen/error.txt")
puts "ALL OK"
