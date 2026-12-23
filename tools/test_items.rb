# Stub test for game/shared/DualScreenItems.rb: ruby tools/test_bag.rb [v19|uranium]
require "tmpdir"
require "json"
PLUGIN = File.expand_path("../../game/shared/DualScreenItems.rb", __FILE__)
OLD_API = ARGV[0] == "uranium"
Dir.chdir(Dir.mktmpdir)
Dir.mkdir("DualScreen")
$fails = 0
def ok(what, cond); puts "#{cond ? 'ok  ' : 'FAIL'} #{what}"; $fails += 1 if !cond; end
def _INTL(s, *_a); s; end

module DualScreenExport
  DIR = "DualScreen"
  def self.write_file(f, t); File.binwrite(f, t); end
  def self.json(o); JSON.generate(o); end
  def self.log_error(e); raise e; end
  def self.const_id(m, n); m.const_get(n); end
  def self.iid(i); PBItems.constants.find { |c| PBItems.const_get(c) == i }.to_s; end
end
module DualScreenCheats
  CMD_FILE = "DualScreen/cmd.json"
  RESULT_FILE = "DualScreen/cmd_result.json"
  def self.parse_json(s); JSON.parse(s); end
  def self.process_commands(*_a); $processed = true; end
end
module DualScreenHooks
  def self.register(k, m, &body)
    c = Object.const_get(k); o = "__o_#{m}"
    c.send(:alias_method, o, m)
    c.send(:define_method, m) { |*a, &b| body.call(self, o, a, b) }
  end
end
class Bag
  attr_reader :q
  def initialize; @q = Hash.new(0); end
  def pbQuantity(i); @q[i]; end
  def pbHasItem?(i); @q[i] > 0; end
  def pbDeleteItem(i); @q[i] -= 1; end
end
$PokemonBag = Bag.new
Mv = Struct.new(:pp, :total_pp)
Pk = Struct.new(:personalID, :moves, :name) { def egg?; false; end }
Bt = Struct.new(:index, :pokemonIndex) { def fainted?; false; end }

if OLD_API
  ITEMUSE = 5; ITEMBATTLEUSE = 6
  module PBItems; POKEBALL = 1; POTION = 2; NUGGET = 3; XATTACK = 4; def self.maxValue; 4; end; def self.getName(i); "item#{i}"; end; end
  $ItemData = [nil, [0, 0, 0, 0, 0, 0, 2], [0, 0, 0, 0, 0, 1, 1], [0] * 7, [0, 0, 0, 0, 0, 0, 2]]
  def pbIsPokeBall?(i); i == 1; end
  def pbIsImportantItem?(_i); false; end
  def pbConsumeItemInBattle(bag, i); bag.pbDeleteItem(i); end
  module ItemHandlers
    def self.hasBattleUseOnPokemon(i); i == 2; end
    def self.hasBattleUseOnBattler(i); i == 1 || i == 4; end
  end
  BALL = 1; POTION = 2
else
  module GameData; class Item
    attr_reader :id, :battle_use, :field_use
    def initialize(i, b, f); @id = i; @battle_use = b; @field_use = f; end
    def name; @id.to_s; end
    def is_machine?; false; end
    def can_hold?; true; end
    ALL = {}
    def self.get(i); ALL[i] || raise("no #{i}"); end
    def self.try_get(i); ALL[i]; end
    def self.each(&b); ALL.values.each(&b); end
  end; end
  [[:POKEBALL, 4, 0], [:POTION, 1, 1], [:ETHER, 2, 1], [:XATTACK, 3, 0], [:POKEDOLL, 5, 0], [:NUGGET, 0, 0]].each { |a| GameData::Item::ALL[a[0]] = GameData::Item.new(*a) }
  module ItemHandlers; def self.hasOutHandler(_i); false; end; end
  BALL = :POKEBALL; POTION = :POTION
end

class PokeBattle_Battle
  attr_reader :scene, :choice, :battlers, :party1, :said
  def initialize; @said = []; @party1 = [Pk.new(11, [Mv.new(5, 5)], "A"), Pk.new(22, [Mv.new(9, 10), Mv.new(1, 20)], "B")]
    @battlers = [Bt.new(0, 0), Bt.new(1, 0)]; @scene = PokeBattle_Scene.new(self); end
  def pbParty(_i); @party1; end
  def eachOtherSideBattler(_i); yield @battlers[1]; end
  def pbDisplay(m); @said << m; end
  # one turn: the menu, then the bag branch
  def turn(refuse = false)
    @choice = nil
    cmd = @scene.pbCommandMenuEx(0, [], 0)
    return [:menu, cmd] if cmd != 1
    if OLD_API then @choice = @scene.pbItemMenu(0)
    else
      @scene.pbItemMenu(0, true) do |item, use, target, move, msg|
        if refuse then msg.pbDisplay("no!"); msg.pbRefresh; next false; end
        @choice = [item, use, target, move]; true
      end
    end
    [:bag, @choice]
  end
end
class PokeBattle_SafariZone < PokeBattle_Battle; end
class PokeBattle_Scene
  def initialize(b); @battle = b; end
  def pbInputUpdate; end
  def pbCommandMenuEx(_i, _t, _m = 0)
    30.times { pbInputUpdate }
    0                                      # the player picks Fight
  end
  def pbItemMenu(*_a); raise "the real bag opened"; end
end
load PLUGIN

def push(*c); File.write("DualScreen/cmd.json", JSON.generate(c)); end
def res; JSON.parse(File.read("DualScreen/cmd_result.json"))["results"][0]; end
now = Time.now.to_f
b = PokeBattle_Battle.new

DualScreenItems.state
items = JSON.parse(File.read("DualScreen/bag.json"))["items"]
ok "bag.json: ball / potion / X item", items["POKEBALL"]["b"] == "ball" && items["POTION"]["b"] == "mon" && items["XATTACK"]["b"] == "self"
ok "bag.json: overworld use", items["POTION"]["w"] == (OLD_API ? "pick" : "mon")
ok "nothing sent: normal menu", b.turn == [:menu, 0]
$PokemonBag.q[BALL] = 2; $PokemonBag.q[POTION] = 1
push({ "op" => "battle_use", "id" => "x", "item" => "POKEBALL", "t" => now }, { "op" => "heal", "id" => "y" })
r = b.turn
ok "ball is thrown", r == [:bag, OLD_API ? [1, 0] : [:POKEBALL, 4, 1, -1]]
ok "result says ok", res["ok"] && res["id"] == "x"
ok "other commands stay queued", JSON.parse(File.read("DualScreen/cmd.json")).map { |c| c["op"] } == ["heal"]
ok "one tap = one ball", b.turn == [:menu, 0]
push({ "op" => "battle_use", "item" => "POTION", "pid" => 22, "t" => now })
r = b.turn
ok "potion on the second party member", r == [:bag, OLD_API ? [2, 1] : [:POTION, 1, 1, -1]]
$PokemonBag.q[POTION] = 0
push({ "op" => "battle_use", "item" => "POTION", "pid" => 22, "t" => now })
ok "none left: refused, menu stays", b.turn == [:menu, 0] && !res["ok"]
$PokemonBag.q[POTION] = 1
push({ "op" => "battle_use", "item" => "POTION", "t" => now })
ok "potion without a target: refused", b.turn == [:menu, 0] && !res["ok"]
push({ "op" => "battle_use", "item" => "POKEBALL", "t" => now - 500 })
ok "old tap is ignored", b.turn == [:menu, 0] && !res["ok"]
$PokemonBag.q[OLD_API ? 3 : :NUGGET] = 1
push({ "op" => "battle_use", "item" => "NUGGET", "t" => now })
ok "not a battle item: refused", b.turn == [:menu, 0] && !res["ok"]
push({ "op" => "battle_use", "item" => "POKEBALL", "t" => now })
ok "Safari Zone is left alone", PokeBattle_SafariZone.new.turn == [:menu, 0]
b.turn
if !OLD_API
  $PokemonBag.q[:ETHER] = 1; push({ "op" => "battle_use", "item" => "ETHER", "pid" => 22, "t" => now })
  ok "ether goes to the emptiest move", b.turn == [:bag, [:ETHER, 2, 1, 1]]
  push({ "op" => "battle_use", "item" => "POKEBALL", "t" => now }); b.turn(true)
  ok "the game says no: message shown, reported", b.said == ["no!"] && !res["ok"]
end
begin; DualScreenItems.command({ "op" => "battle_use" }); ok "after the battle", false; rescue => e; ok "after the battle: refused", e.message =~ /over/; end
push({ "op" => "bag_use" }); $game_player = Struct.new(:move_route_forcing).new(true); $processed = false
DualScreenCheats.process_commands; ok "bag commands wait while the game is busy", !$processed
$game_player.move_route_forcing = false; DualScreenCheats.process_commands; ok "and run after that", $processed
puts $fails == 0 ? "ALL OK" : "#{$fails} FAILED"; exit($fails == 0 ? 0 : 1)
