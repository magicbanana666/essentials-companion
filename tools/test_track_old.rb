# Tests DualScreenTrack.rb against the old API (Uranium), with tiny .dat files.
# java -jar jruby-complete-1.7.27.jar --1.8 tools/test_track_old.rb   (newer Ruby works too)
# Written for Ruby 1.8 as well, like the plugin.
require "tmpdir"
require "fileutils"
ROOT = File.expand_path("../..", __FILE__)
Dir.chdir(Dir.mktmpdir)
FileUtils.mkdir_p("Data")
def check(name, cond); raise "FAIL: " + name if !cond; puts "ok  " + name; end

class Scene_Map; def update; end; end
module Graphics; def self.frame_count; 0; end; end
module PBSpecies
  ORCHYNX = 1; METALYNX = 2; CHYINMUNK = 3
  def self.maxValue; 3; end
  def self.getName(i); ["", "Orchynx", "Metalynx", "Chyinmunk"][i]; end
end
module PBMoves
  TACKLE = 1; GROWL = 2; CUT = 3
  def self.maxValue; 3; end
end
module PBItems
  POTION = 1; TM01 = 2; SHINYCHARM = 3
  def self.maxValue; 3; end
  def self.getName(i); ["", "Potion", "TM01", "Shiny Charm"][i]; end
end
module PBAbilities
  OVERGROW = 1; STURDY = 2; RUST = 3
  def self.getName(i); ["", "Overgrow", "Sturdy", "Rust"][i]; end
end
module PBTypes; NUCLEAR = 1; end
class PBEvolution
  EVONAMES = ["Unknown", "Level", "Item", "Location"]
  EVOPARAM = [0, 1, 2, 1]
end
module MessageTypes; Kinds = 1; Entries = 2; AbilityDescs = 3; PlaceNames = 4; end
ITEMUSE = 5; ITEMMACHINE = 8
SHINYPOKEMONCHANCE = 64
MetadataMapPosition = 0
$ItemData = [nil, [1, "Potion", 2, 0, "", 1, 0, 0, 0], [2, "TM01", 4, 0, "", 3, 0, 0, 3], nil]
def hasConst?(m, c); m.const_defined?(c); end
def pbGetMessage(t, i); [nil, "Kind#{i}", "Entry#{i}", "Desc#{i}"][t]; end
def pbGetMessageFromHash(_t, s); s; end
def pbGetMapNameFromId(i); ["", "Moki Town", "Route 1", "Moki House"][i]; end
def pbGetMetadata(id, _k); { 1 => [0, 3, 4], 2 => [0, 3, 5], 3 => [0, 3, 4] }[id]; end
def pbGetBabySpecies(sp); sp == 2 ? 1 : sp; end
def pbRgssOpen(f, m); File.open(f, m) { |x| yield x }; end
def load_data(f)
  case f
  when "Data/tm.dat" then [nil, nil, nil, [1, 2]]
  when "Data/townmap.dat" then [["Tandor", "map", [[3, 4, "Moki Town"], [3, 5, "Route 1"]]]]
  end
end

# dexdata.dat: 76 bytes per species. The others: [offset, length] table, then the data.
def dex(stats, ab1, ab2, hid)
  b = [0] * 76
  6.times { |i| b[10 + i] = stats[i] }
  b[16] = 45; b[18] = 31; b[20] = 3; b[29] = ab1; b[30] = ab2; b[33] = 5; b[35] = 70; b[40] = hid
  b.pack("C*")
end
def table(parts, unit)
  off = parts.length * 8; head = ""; body = ""
  parts.each { |p| head << [off + body.length, p.length / unit].pack("VV"); body << p }
  head + body
end
def put(f, s); File.open("Data/" + f, "wb") { |x| x.write(s) }; end
put("dexdata.dat", dex([1, 2, 3, 4, 5, 6], 1, 0, 3) + dex([9] * 6, 1, 2, 0) + dex([7] * 6, 2, 0, 0))
put("attacksRS.dat", table([[1, 1, 7, 2].pack("v*"), [1, 1].pack("v*"), ""], 2))
put("eggEmerald.dat", table([[2].pack("v*"), "", ""], 2))
put("evolutions.dat", table([[1, 16, 2].pack("Cvv"), [0x41, 16, 1].pack("Cvv") + [2, 1, 3].pack("Cvv"), ""], 1))

class PokeBattle_Pokemon
  attr_accessor :species, :level, :hp, :name, :personalID, :shinyflag, :form
  @@pid = 100
  def initialize(sp, lv, *_a); @species = sp; @level = lv; @hp = 20; @form = 0; @name = PBSpecies.getName(sp); @personalID = (@@pid += 1); end
  def isShiny?; @shinyflag; end
  def egg?; false; end
  def gender; 0; end
end
class PokeBattle_Trainer
  attr_accessor :party, :name, :id
end
$Trainer = PokeBattle_Trainer.new
$Trainer.name = "Th\303\251o"; $Trainer.id = 77; $Trainer.party = [PokeBattle_Pokemon.new(1, 10)]
class Bag; def pbQuantity(i); i == 3 ? 1 : 0; end; end
$PokemonBag = Bag.new
MapStub = Struct.new(:map_id)
$game_map = MapStub.new(2)
def pbAddPokemon(pk, lv = nil, _seen = true)
  pk = PokeBattle_Pokemon.new(pk, lv) if pk.is_a?(Integer)
  $Trainer.party.push(pk)
  true
end
def pbAutoplayOnSave; :played; end
class PokeBattle_Battle
  attr_reader :party2, :opponent, :internalbattle
  attr_accessor :catch_nr, :result
  def initialize(foes, result, opponent = nil); @party2 = foes; @result = result; @opponent = opponent; @internalbattle = true; end
  def pbCommandPhase; end
  def pbEndOfBattle; end
  def pbOwnedByPlayer?(i); i == 0; end
  def pbStorePokemon(pk); pk.name = "Nick"; end
  def pbStartBattle(_canlose = false)
    pbStorePokemon(@party2[0]) if @result == 4
    @result
  end
end
class PokeBattle_OnlineBattle < PokeBattle_Battle; end
class PokeBattle_Battler
  attr_reader :pokemon, :battle, :index
  def initialize(b, pk, i); @battle = b; @pokemon = pk; @index = i; end
  def pbFaint(_show = true); @pokemon.hp = 0; true; end
end

# the parts of the Uranium plugin that the tracker uses
module DualScreenExport
  DIR = "DualScreen"
  BATTLE_CLASSES = ["PokeBattle_Battle"]
  def self.log_error(e); raise e; end
  def self.idle?; true; end
end
PLUGIN = File.open(ROOT + "/game/uranium/DualScreenCompanion.rb", "rb") { |f| f.read.gsub("\r\n", "\n") }
def method_text(m)
  i = PLUGIN =~ /^  def self\.#{Regexp.escape(m)}[ (;\n]/ or raise "no " + m
  part = PLUGIN[i..-1]
  first = part[/\A.*$/]
  first =~ /; end\z/ ? first : part[/\A.*?^  end$/m]
end
%w[bin json json_str write_file const_map sid iid mid type_name species_name item_name file? species_icon mon_icon].each do |m|
  DualScreenExport.module_eval(method_text(m))
end
module DualScreenCheats
  @speed = 3
  def self.current_speed; @speed; end
  def self.set_speed(v); @speed = v; end
  def self.run(cmd); cmd["op"] == "pkmn_add" ? pbAddPokemon(2, 5) : "other"; end
end
%w[parse_json ch j_ws j_value j_string].each { |m| DualScreenCheats.module_eval(method_text(m)) }
module DualScreenHooks
  module_eval(PLUGIN[/^module DualScreenHooks\n(.*?)^end/m, 1])
end
load ROOT + "/game/shared/DualScreenTrack.rb"
load ROOT + "/game/shared/DualScreenTrack.rb"      # F12 runs the scripts again

def jread(f); DualScreenCheats.parse_json(File.open("DualScreen/" + f, "rb") { |x| x.read }); end
def frames(n); n.times { DualScreenTrack.update }; end
def fight(foes, result, opp = nil, klass = PokeBattle_Battle); klass.new(foes, result, opp).pbStartBattle(false); end

frames(1)
d = jread("dex.json"); o = d["species"]["ORCHYNX"]; m = d["species"]["METALYNX"]
check "dex: stats in the app's order", o["s"] == [1, 2, 3, 5, 6, 4]
check "dex: abilities", o["a"] == ["OVERGROW"] && o["h"] == ["RUST"] && m["a"] == ["OVERGROW", "STURDY"] && d["abilities"]["RUST"] == ["Rust", "Desc3"]
check "dex: evolutions", o["e"] == [["METALYNX", "Level", 16, nil]] && !o.has_key?("p") && m["p"] == "ORCHYNX" && m["e"] == [["CHYINMUNK", "Item", "POTION", "Item"]]
check "dex: moves", o["l"].map { |lv, i| [lv, d["moves"][i]] } == [[1, "TACKLE"], [7, "GROWL"]] && o["g"].map { |i| d["moves"][i] } == ["GROWL"]
check "dex: TM", d["moves"][o["t"][0]] == "CUT" && d["tms"][o["t"][0].to_s] == "TM01" && d["species"]["CHYINMUNK"]["t"] == []
check "dex: rest", [o["c"], o["d"], o["ht"], o["wt"], o["cr"], o["gr"], o["gd"]] == ["Kind1", "Entry1", 5, 70, 45, "Parabolic", "FemaleOneEighth"]

frames(30)
h = jread("hunt.json")
check "odds", h["odds"]["chance"] == 64 && h["odds"]["charm"] == true && h["total"] == 0
fight([PokeBattle_Pokemon.new(3, 4)], 3)
fight([PokeBattle_Pokemon.new(3, 4)], 1, :trainer)
fight([PokeBattle_Pokemon.new(3, 4)], 1, nil, PokeBattle_OnlineBattle)
check "only wild battles count", jread("hunt.json")["enc"] == { "CHYINMUNK" => 1 }
check "speed is left alone", DualScreenCheats.current_speed == 3
s = PokeBattle_Pokemon.new(3, 5); s.shinyflag = true
fight([s], 3)
h = jread("hunt.json")
check "shiny logged, speed 1x", h["shinies"][0]["sp"] == "CHYINMUNK" && h["shinies"][0]["name"] == "Chyinmunk" && h["shinies"][0]["map"] == "Route 1" && h["last"]["slowed"] == true && DualScreenCheats.current_speed == 1
check "continue = soft reset", pbAutoplayOnSave == :played && jread("hunt.json")["loads"] == 1

DualScreenCheats.run("op" => "nuzlocke", "on" => true)
n = jread("nuzlocke.json")
check "nuzlocke on", n["on"] == true && n["areas"] == {}
fight([PokeBattle_Pokemon.new(3, 4)], 3)
c = PokeBattle_Pokemon.new(2, 4)
fight([c], 4)
n = jread("nuzlocke.json"); a = n["areas"]["0,3,5"]
check "area + results", a["name"] == "Route 1" && a["enc"].map { |e| e["res"] } == ["ran", "caught"] && a["enc"][1]["fam"] == "ORCHYNX"
check "catch remembered with its nickname", n["mons"][c.personalID.to_s]["name"] == "Nick" && n["mons"][c.personalID.to_s]["area"] == "0,3,5"
$game_map.map_id = 3
pbAddPokemon(1, 5)
g = jread("nuzlocke.json")["areas"]["0,3,4"]
check "gift for the town", g["name"] == "Moki Town" && g["enc"].length == 1 && g["enc"][0]["res"] == "gift"
DualScreenCheats.run("op" => "pkmn_add")
check "cheats are no gifts", jread("nuzlocke.json")["areas"]["0,3,4"]["enc"].length == 1
me = $Trainer.party[0]
PokeBattle_Battler.new(PokeBattle_OnlineBattle.new([], 1), me, 0).pbFaint
b = PokeBattle_Battle.new([PokeBattle_Pokemon.new(3, 4)], 1)
PokeBattle_Battler.new(b, b.party2[0], 1).pbFaint
frames(0)
check "online battles and foes are no deaths", DualScreenTrack.data["nuz"].values[0]["dead"] == []
PokeBattle_Battler.new(b, me, 0).pbFaint
b.pbStartBattle
n = jread("nuzlocke.json")
check "fainted = dead", n["dead"].length == 1 && n["dead"][0]["pid"] == me.personalID && n["dead"][0]["how"] == "battle" && n["dead"][0]["sp"] == "ORCHYNX"
key = n["save"]
DualScreenTrack.instance_variable_set("@data", nil)
check "track.dat reloads", DualScreenTrack.data["nuz"][DualScreenTrack.save_key]["on"] == true && key.length > 5
puts "ALL OK"
