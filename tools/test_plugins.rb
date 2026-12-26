# Quick test of the plugins with a fake game.
# java -jar jruby-complete.jar tools/test_plugins.rb   (normal ruby works too)
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
SHARED = File.expand_path("../game/shared", __dir__)
Dir.chdir(Dir.mktmpdir)   # the plugins write DualScreen/boot.txt on load

class Scene_Map; def update; end; end
class PokeBattle_Battle; def pbCommandPhase; :original_cmd; end; def pbEndOfBattle; :original_end; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; @h ||= EventHandler.new; end; def self.onMapChange=(v); end; end
class PokemonEncounters; def choose_wild_pokemon(*a); [:PIDGEY, 5]; end; end
def pbGenerateWildPokemon(*a); nil; end
module PluginManager; def self.runPlugins; :plugins_ran; end; end

load File.join(GAME, "DualScreenExport.rb")
load File.join(SHARED, "DualScreenBattle.rb")
load File.join(GAME, "DualScreenCheats.rb")
load File.join(SHARED, "DualScreenField.rb")

# hooks are there after loading
$exported = 0
module DualScreenExport; def self.battle_update(b); $exported += 1; end; end
raise "cmd hook" unless PokeBattle_Battle.new.pbCommandPhase == :original_cmd && $exported == 1
raise "encounter hook" unless PokemonEncounters.new.choose_wild_pokemon == [:PIDGEY, 5]

# a plugin redefines the methods, like ZUD does
class PokeBattle_Battle; def pbCommandPhase; :zud_cmd; end; end
class PokemonEncounters; def choose_wild_pokemon(*a); [:RATTATA, 3]; end; end
PokeBattle_Battle.new.pbCommandPhase
raise "should be overridden now" unless $exported == 1
# and the hooks are back after runPlugins
raise "runPlugins result" unless PluginManager.runPlugins == :plugins_ran
raise "cmd hook after plugins" unless PokeBattle_Battle.new.pbCommandPhase == :zud_cmd && $exported == 2
raise "encounter hook after plugins" unless PokemonEncounters.new.choose_wild_pokemon == [:RATTATA, 3]
# installing twice shouldn't wrap twice
DualScreenHooks.install
PokeBattle_Battle.new.pbCommandPhase
raise "double wrap" unless $exported == 3

# JSON
cmd = '[{"id":"a1","op":"pkmn_edit","slot":0,"fields":{"name":"Zap \"Z\"","level":55,"shiny":true,"iv":[31,31,0,31,31,31],"moves":["THUNDERBOLT","SURF"],"item":"","nature":null}},{"op":"money","value":1e3}]'
r = DualScreenCheats.parse_json(cmd)
raise "parse fail" unless r[0]["fields"]["name"] == 'Zap "Z"' && r[0]["fields"]["iv"][2] == 0 && r[0]["fields"]["item"] == "" && r[0]["fields"].key?("nature") && r[1]["value"] == 1000.0
out = DualScreenExport.json({ "a" => [1, 2.5, nil, true, "x\"y\n"], :b => { "c" => :sym } })
raise "json fail" unless out == '{"a":[1,2.5,null,true,"x\"y\n"],"b":{"c":"sym"}}'
# play time and repel steps
module Graphics; def self.frame_count; 40 * 3725; end; def self.frame_rate; 40; end; end
class FakeTrainer; def name; "Red"; end; def badge_count; 2; end; def badges; [true, false, true]; end; def money; 1234; end; end
class FakeGlobal; attr_accessor :repel; end
$Trainer = FakeTrainer.new; $PokemonGlobal = FakeGlobal.new; $PokemonGlobal.repel = 87
pl = DualScreenExport.send(:player_info)
raise "player_info #{pl.inspect}" unless pl["playtime"] == 3725 && pl["repel"] == 87 && pl["badge_list"] == [true, false, true] && pl["money"] == 1234
$PokemonGlobal.repel = nil
raise "repel nil" unless DualScreenExport.send(:player_info)["repel"] == 0
$Trainer = nil; $PokemonGlobal = nil
puts "ALL OK"
