# Stub test for the battle insight export (DualScreenBattle in DualScreenExport.rb).
# Run with:  java -jar jruby-complete.jar tools/test_battle.rb   (or MRI ruby)
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
Dir.chdir(Dir.mktmpdir)

def check(name, cond)
  raise "FAIL: #{name}" unless cond
  puts "ok  #{name}"
end

#--- minimal Essentials stubs ---------------------------------------------------
class Scene_Map; def update; end; end
class EventHandler; def +(p); self; end; end
module Events; def self.onMapChange; @h ||= EventHandler.new; end; def self.onMapChange=(v); end; end
module PluginManager; def self.runPlugins; end; end
module Settings; ENABLE_CRITICAL_CAPTURES = true; end
module PBEffects; TrickRoom = 0; Reflect = 1; LightScreen = 2; AuroraVeil = 3; Tailwind = 4
  Spikes = 5; ToxicSpikes = 6; StealthRock = 7; StickyWeb = 8; Boost = 9; end
module Effectiveness
  NORMAL_EFFECTIVE = 8
  def self.calculate(atk, *defs)
    defs.compact.inject(8) { |a, d| a * (atk == :ELECTRIC && d == :WATER ? 2 : atk == :ELECTRIC && d == :GROUND ? 0 : 1) }
  end
end
module GameData
  class Simple
    attr_reader :id, :name, :description
    def initialize(id, name, desc = ""); @id = id; @name = name; @description = desc; end
  end
  class Item < Simple
    def is_poke_ball?; @id.to_s.end_with?("BALL"); end
    def self.try_get(id); new(id, id.to_s.capitalize.sub("ball", " Ball")); end
    def self.get(id); try_get(id); end
    def self.exists?(id); false; end
    def self.icon_filename(id); "Graphics/Items/#{id}"; end
  end
  class Species
    def self.icon_filename(*a); "icon.png"; end
    def self.icon_filename_from_pokemon(pk); "icon_#{pk.name}.png"; end
  end
  class Move; def self.get(id); raise "no data"; end; end
  class Type; def self.each; end; end
end
module BallHandlers
  def self.modifyCatchRate(ball, rate, battle, battler, ub); ball == :ULTRABALL ? rate * 2 : rate; end
  def self.isUnconditional?(ball, battle, battler); ball == :MASTERBALL; end
end

class PokeBattle_DamageState
  attr_accessor :typeMod, :calcDamage, :critical, :initialHP
  def reset; @typeMod = 0; @calcDamage = 0; @critical = false; end
end
class Side; attr_reader :effects; def initialize; @effects = [0] * 10; end; end
class Field
  attr_reader :effects; attr_accessor :weather, :terrain, :weatherDuration, :terrainDuration
  def initialize; @effects = [0] * 10; @weather = :Rain; @terrain = :None; @weatherDuration = 3; end
end
class FakeScene; attr_reader :msgs; def initialize; @msgs = []; end; def pbDisplayMessage(m); @msgs.push(m); end; end

class PokeBattle_Battle
  attr_reader :battlers, :field, :sides, :opponent, :scene
  def initialize(battlers, opponent = nil)
    @battlers = battlers; @opponent = opponent; @field = Field.new; @sides = [Side.new, Side.new]; @scene = FakeScene.new
    battlers.each { |b| b.battle = self }
  end
  def pbRandom(x); rand(x); end
  def pbWeather; @field.weather; end
  def wildBattle?; @opponent.nil?; end
  def pbDisplay(m); @scene.pbDisplayMessage(m); end
  def pbParty(i); i == 1 ? @battlers.select(&:opposes?).map(&:pokemon) + [Pkmn.new("Reserve", 9, true)] : []; end
  def pbCommandPhase; :cmd; end
  def pbEndOfBattle; end
end

class PokeBattle_Move
  attr_accessor :calcType
  attr_reader :type, :priority, :name, :pp, :total_pp, :id
  def initialize(id, type, power, cat = 0); @id = id; @type = type; @power = power; @cat = cat; @priority = 0; @name = id.to_s; @pp = 10; @total_pp = 10; end
  def category; @cat; end
  def statusMove?; @cat == 2; end
  def multiHitMove?; false; end
  def pbTarget(u); Struct.new(:num_targets, :id).new(1, :NearOther); end
  def pbCalcType(user); @powerBoost = true; @type; end
  def pbCalcTypeMod(t, user, target); Effectiveness.calculate(t, *target.pbTypes(true)); end
  def pbIsCritical?(user, target); true; end   # would always crit if not hooked
  def pbCalcDamage(user, target, n = 1)
    target.damageState.critical = pbIsCritical?(user, target)
    user.effects[PBEffects::Boost] = 99                       # side effects that must be undone
    user.battle.pbDisplay("boost!")
    dmg = @power * (85 + user.battle.pbRandom(16)) / 100
    dmg = dmg * target.damageState.typeMod / 8
    dmg *= 2 if target.damageState.critical
    target.damageState.calcDamage = dmg
  end
end

class Pkmn
  attr_reader :name, :level
  def initialize(name, level, fainted = false); @name = name; @level = level; @fainted = fainted; end
  def species; :PIKACHU; end
  def species_data; Struct.new(:catch_rate, :evs).new(190, { SPEED: 2 }); end
  def iv; { HP: 31, ATTACK: 0, DEFENSE: 5, SPECIAL_ATTACK: 6, SPECIAL_DEFENSE: 7, SPEED: 8 }; end
  def nature; GameData::Simple.new(:TIMID, "Timid"); end
  def fainted?; @fainted; end
  def egg?; false; end
  def type1; :WATER; end
  def type2; nil; end
end

class Battler
  attr_accessor :battle, :hp
  attr_reader :index, :effects, :stages, :damageState, :moves, :pokemon, :totalhp, :level, :name
  def initialize(index, name, types, moves, hp = 100)
    @index = index; @name = name; @types = types; @moves = moves; @hp = hp; @totalhp = 100; @level = 50
    @effects = [0] * 10; @stages = { ATTACK: 0, SPEED: index == 1 ? 2 : 0 }; @damageState = PokeBattle_DamageState.new
    @pokemon = Pkmn.new(name, 50)
  end
  def opposes?(i = 0); (@index & 1) != (i & 1); end
  def fainted?; @hp <= 0; end
  def pbTypes(*a); @types; end
  def type1; @types[0]; end
  def type2; @types[1]; end
  def status; :NONE; end
  def pbSpeed; @index == 1 ? 120 : 80; end
  def species; :PIKACHU; end
  def attack; 50; end
  def spatk; 60; end
  def ability; GameData::Simple.new(:STATIC, "Static", "May paralyze on contact."); end
  def abilityActive?; true; end
  def item; nil; end
  def pokemonIndex; 0; end
  def pbHasType?(t); @types.include?(t); end
  def hasActiveAbility?(*a); false; end
  def airborne?; false; end
end

$Trainer = Struct.new(:party, :pokedex).new([Pkmn.new("Mine", 50)], Struct.new(:owned_count).new(40))
$PokemonBag = Struct.new(:pockets).new([nil, [[:POTION, 2]], [[:POKEBALL, 5], [:ULTRABALL, 1], [:MASTERBALL, 1]]])

load File.join(GAME, "DualScreenExport.rb")

#--- 1. degrades gracefully: battlers with only what the old battle_info needs --------
class Bare; def pbTypes(*a); [:NORMAL]; end; def species; :X; end; def name; "X"; end; def totalhp; 1; end; def status; nil; end; def index; 1; end; def opposes?(*a); true; end; def fainted?; false; end; def level; 5; end; def hp; 1; end; def moves; []; end; end
bare_battle = Object.new
bare_battle.instance_variable_set(:@battlers, [Bare.new])
r = DualScreenExport.battle_info(bare_battle)
check("bare battle exports basics", r.is_a?(Hash) && r["foes"].size == 1 && r["v"] == 2)
check("bare battle: no catch list crash", r["foes"][0].key?("catch") ? r["foes"][0]["catch"].nil? || r["foes"][0]["catch"].is_a?(Array) : true)
check("enrich survives a nil battle", (DualScreenBattle.enrich(Object.new, { "foes" => [], "mine" => [] }) rescue :raised) != :raised)

#--- 2. hooks in place -------------------------------------------------------------
check("pbRandom/pbIsCritical? hooked", DualScreenBattle.hooked?)

#--- 3. a wild single battle ---------------------------------------------------------
thunder = PokeBattle_Move.new(:THUNDERBOLT, :ELECTRIC, 100, 1)
growl   = PokeBattle_Move.new(:GROWL, :NORMAL, 0, 2)
mine = Battler.new(0, "Pika", [:ELECTRIC], [thunder, growl])
foe  = Battler.new(1, "Squirt", [:WATER], [PokeBattle_Move.new(:TACKLE, :NORMAL, 40)], 50)
battle = PokeBattle_Battle.new([mine, foe])
thunder.calcType = :ORIG
srand(1234); before = rand(1000); srand(1234)
r = DualScreenExport.battle_info(battle)
check("RNG untouched by the damage calc", rand(1000) == before)
mv = r["mine"][0]["moves"][0]
check("min/max roll, no crit: 2x vs water", mv["dmg"]["1"] == { "min" => 170, "max" => 200 })
check("status move has no dmg", r["mine"][0]["moves"][1]["dmg"].nil?)
check("priority exported", mv["pri"] == 0)
check("user effects restored", mine.effects[PBEffects::Boost] == 0)
check("move ivars restored", thunder.calcType == :ORIG)
check("messages swallowed, scene restored", battle.scene.is_a?(FakeScene) && battle.scene.msgs.empty?)
check("normal crits still work after calc", thunder.pbIsCritical?(mine, foe) == true && DualScreenBattle.roll.nil?)
f = r["foes"][0]
check("foe info", f["ability"]["name"] == "Static" && f["stages"] == { "SPEED" => 2 } && f["speed"] == 120 && f["nature"] == "Timid")
check("ivs/ev yield", f["ivs"] == [31, 0, 5, 6, 7, 8] && f["ev_yield"] == [0, 0, 0, 0, 0, 2])
check("foe moves vs me", f["moves"][0]["dmg"]["0"]["min"] == 34 && f["moves"][0]["party_eff"] == [1.0])
check("field", r["field"]["weather"] == "Rain" && r["field"]["terrain"].nil?)
c = f["catch"]
check("catch list sorted, master ball first", c.map { |h| h["id"] } == ["MASTERBALL", "ULTRABALL", "POKEBALL"] && c[0]["pct"] == 100.0)
# Poké Ball at 50% HP, rate 190: x = (300-100)*190/300 = 126, y = floor(65536/(255/126)^0.1875) = 57997
y = (65536 / ((255.0 / 126)**0.1875)).floor; p = y / 65536.0; q = (126 / 12) / 256.0
expect = ((q * p + (1 - q) * p**4) * 1000).round / 10.0
check("catch chance formula (#{c[2]['pct']}%)", c[2]["pct"] == expect)
check("no trainer in wild battle", r["trainer"].nil?)

#--- 4. immunity and trainer team ------------------------------------------------------
foe2 = Battler.new(1, "Geo", [:GROUND], [], 80)
battle2 = PokeBattle_Battle.new([Battler.new(0, "Pika", [:ELECTRIC], [thunder]), foe2], Struct.new(:full_name).new("Hiker Bob"))
r2 = DualScreenExport.battle_info(battle2)
check("immune", r2["mine"][0]["moves"][0]["dmg"]["1"]["immune"] == true)
t = r2["trainer"]
check("trainer team", t["names"] == ["Hiker Bob"] && t["team"].size == 2 && t["team"][0]["active"] && t["team"][1]["fainted"])
check("no catch in trainer battle", !r2["foes"][0].key?("catch"))

#--- 5. a raising move is left out, the rest still exported --------------------------------
class OwnCalcMove < PokeBattle_Move; def pbCalcDamage(*a); raise "never called"; end; end
class RaiseMove < PokeBattle_Move
  def pbCalcDamage(u, t, n = 1); u.effects[PBEffects::Boost] = 7; u.battle.pbRandom(16); raise "boom"; end
end
RaiseMove.send(:remove_method, :pbCalcDamage)   # inherits the safe one ...
class RaiseMove; def pbCalcTypeMod(t, u, tg); u.effects[PBEffects::Boost] = 7; raise "boom"; end; end   # ... but raises midway
a = Battler.new(0, "A", [:NORMAL], [OwnCalcMove.new(:OWN, :NORMAL, 50), RaiseMove.new(:BAD, :NORMAL, 50), thunder])
battle3 = PokeBattle_Battle.new([a, Battler.new(1, "B", [:WATER], [])])
r3 = DualScreenExport.battle_info(battle3)
mv3 = r3["mine"][0]["moves"]
check("move with its own pbCalcDamage omitted", mv3[0]["dmg"] == {})
check("raising move omitted, others kept", mv3[1]["dmg"] == {} && mv3[2]["dmg"]["1"]["max"] == 200)
check("state restored after a raise", a.effects[PBEffects::Boost] == 0)
check("roll reset after a raise", DualScreenBattle.roll.nil?)
puts "ALL OK"
