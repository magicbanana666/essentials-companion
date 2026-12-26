# Runs the commands of game/uranium/DualScreenField.rb (and the other plugins) with Uranium's
# own bag, items, Pokemon, boxes and encounters. Only the screens are fake.
#   ruby tools/test_uranium_field.rb <scripts> <folder with Data/>
load File.join(File.dirname(__FILE__),"test_uranium_env.rb")

$log=[]
def pbFadeOutIn(z); yield; end
def pbFadeOutInWithMusic(z); yield; end
class PokemonScreen_Scene
  def pbStartScene(party,help,annot=nil,multi=false); $log.push("party"); end
  def pbSelect(i); $log.push("select"+i.to_s); end
  def pbDisplay(t); $log.push(t); end
  def pbDisplayConfirm(t); true; end
  def pbEndScene; $log.push("end"); end
  def method_missing(*a); nil; end
end
class PokemonScreen
  def initialize(scene,party); @scene=scene; @party=party; end
  def pbStartScene(help,double,annot=nil); @scene.pbStartScene(@party,help,annot); end
  def pbEndScene; @scene.pbEndScene; end
  def pbDisplay(t); @scene.pbDisplay(t); end
  def pbConfirm(t); true; end
  def pbRefresh; end
  def pbHardRefresh; end
  def pbRefreshAnnotations(p); end
end
# the real give and take code
src=File.open(Dir[SC+"/0129*.rb"][0],"rb"){|f| f.read}
part=src[/^  def pbTakeMail.*?^  def pbPokemonGiveScreen/m].sub(/  def pbPokemonGiveScreen\z/,"")
PokemonScreen.class_eval(part)
class PokemonEvolutionScene
  def pbStartScreen(pk,sp); @pk=pk; @sp=sp; end
  def pbEvolution(cancel=true); @pk.species=@sp if !$cancel; $log.push("evo"); end
  def pbEndScreen; end
end
class PokemonStorageScreen
  def initialize(scene,storage); @scene=scene; end
  def pbStartScreen(mode)
    @scene.instance_variable_set("@storage",$PokemonStorage)
    $log.push("pc"+mode.to_s); @scene.pbStartBox(self,mode)
    $in_pc.call if $in_pc
    @scene.pbCloseBox
  end
end
def pbPCItemStorage; $game_temp.message_window_showing=true; raise "boom"; end
def pbRelearnMoveScreen(pk); true; end
def pbEnterPokemonName(*a); "Bob"; end
def pbHatch(pk); $log.push("hatch"); pk.name="Hatched"; end
def pbMapInterpreterRunning?; $busy; end
def pbPlayDecisionSE; end
module Kernel; def self.pbUseKeyItemInField(i); $log.push("field "+i.to_s); end; def self.pbConfirmMessage(*a); true; end; end
class FakeTrainer
  attr_accessor :party,:id,:name,:owned,:seen,:badges,:money
  def initialize; @id=1; @name="A"; @owned=[]; @seen=[]; @badges=[true]+[false]*7; @money=100; @party=[]; end
  def numbadges; 1; end
  def language; 0; end
  def pokemonCount; @party.length; end
  def trainertype; 0; end
  def outfit; 0; end
  def gender; 0; end
  def ot; @name; end
  def formseen; {}; end
  def firstPokemon; @party[0]; end
end
class Anything; def method_missing(n,*a); nil; end; end
class Global < Anything; attr_accessor :repel,:nuzlocke,:surfing; end
class Temp; attr_accessor :message_window_showing,:player_transferring; end
class Player; attr_accessor :through,:x,:y,:move_route_forcing; def initialize; @x=1; @y=2; end; def moving?; false; end; def jumping?; false; end; end
class GMap; attr_accessor :map_id; def initialize; @map_id=30; end; def width; 20; end; def height; 20; end; end
def pbGetMapNameFromId(i); "Map "+i.to_s; end
def pbGetCurrentRegion(d=0); 0; end
$Trainer=FakeTrainer.new; $PokemonGlobal=Global.new; $game_temp=Temp.new; $game_player=Player.new; $game_map=GMap.new
$PokemonTemp=PokemonTemp.new; $PokemonSystem=Anything.new; $game_screen=Anything.new
$game_variables=Hash.new(0); $game_switches={}
$PokemonBag=PokemonBag.new
class PokemonStorage; def backgroundCount; 16; end; end
$PokemonStorage=PokemonStorage.new
plugins(PLUGINS)
plugins(PLUGINS) if ARGV[2]=="twice"      # F12

C=DualScreenCheats; X=DualScreenExport
def send_cmds(*list); X.write_file(C::CMD_FILE,X.json(list)); end
def answer; C.parse_json(File.open(C::RESULT_FILE,"rb"){|f| f.read})["results"]; end
def cmd(h); File.delete(C::RESULT_FILE) if File.exist?(C::RESULT_FILE); send_cmds({"id"=>1}.update(h)); C.process_commands; answer[0]; end
def field; C.parse_json(File.open("DualScreen/field.json","rb"){|f| f.read}); end
def species(name); X.const_id(PBSpecies,name); end
def item(name); X.const_id(PBItems,name); end
def have(name); $PokemonBag.pbQuantity(item(name)); end

mon=PokeBattle_Pokemon.new(species("ORCHYNX"),20,$Trainer); other=PokeBattle_Pokemon.new(species("BIRBIE"),10,$Trainer)
$Trainer.party=[mon,other]; pid=mon.personalID
$scene=Scene_Map.new

# settings
C.field_tick
ok("field.json is written",field["groups"].include?("tms") && field["clean_tms"]==false)
ok("level cap",cmd("op"=>"level_cap","cap"=>25)["ok"] && field["cap"]==25)
gr=mon.growthrate; bt=PokeBattle_Battle.allocate
ok("no cap outside a battle",PBExperience.pbAddExperience(mon.exp,500000,gr)>PBExperience.pbGetStartExperience(26,gr))
C.with_cap(bt){
  ok("stops at the cap",PBExperience.pbAddExperience(mon.exp,500000,gr)==PBExperience.pbGetStartExperience(25,gr))
  hi=PBExperience.pbGetStartExperience(40,gr)
  ok("nothing above the cap, and none lost",PBExperience.pbAddExperience(hi,5000,gr)==hi)
}
cmd("op"=>"level_cap","cap"=>0)
cmd("op"=>"encounters","on"=>false)
$stepped=false; pbBattleOnStepTaken; ok("no encounters while walking",!$stepped)
cmd("op"=>"encounters","on"=>true); pbBattleOnStepTaken; ok("encounters back on",$stepped)
ball=item("POKeBALL"); ball=item("GREATBALL") if ball<=0
cmd("op"=>"catch_all","on"=>true); ok("every ball catches",BallHandlers.isUnconditional?(ball,bt,nil))
ok("not in other battle classes",!BallHandlers.isUnconditional?(ball,Anything.new,nil))
cmd("op"=>"catch_all","on"=>false); ok("normal catching again",!BallHandlers.isUnconditional?(ball,bt,nil))

# encounters
enc=PokemonEncounters.new; data=load_data("Data/encounters.dat"); map=data.keys.sort.find{|k| (data[k][1]||[])[0]}
enc.instance_variable_set("@enctypes",data[map][1]); $game_map.map_id=map
r=cmd("op"=>"wild_pin","species"=>"BIRBIE","method"=>"LandDay","min"=>7,"max"=>9)
list=(1..30).map{enc.pbEncounteredPokemon(0)}
ok("pin: "+r["msg"],list.all?{|e| e[0]==species("BIRBIE") && e[1]>=7 && e[1]<=9})
$game_map.map_id=map+1; C.field_tick; ok("pin gone on another map",field["pin"].nil?)
$game_map.map_id=map
ok("unknown species refused",!cmd("op"=>"wild_pin","species"=>"MISSINGNO")["ok"])

# items
r=cmd("op"=>"give_group","group"=>"tms"); n=$PokemonBag.pockets[4].length
ok("all TMs: "+r["msg"],n>=90 && have("HM01")==0 && have("HM03")==1 && have("TM01")==1)
ok("a second time adds nothing",cmd("op"=>"give_group","group"=>"tms")["msg"]=~/already/ ? true : false)
cmd("op"=>"give_group","group"=>"medicine","qty"=>500); ok("medicine up to a full slot",have("POTION")==BAGMAXPERSLOT)
r=cmd("op"=>"give_group","group"=>"key"); ok("key items: "+r["msg"],have("BICYCLE")==1 && have("SURFBOARD")==0 && have("SUITEKEY")==0)
["balls","berries","battle"].each{|g| ok(g,cmd("op"=>"give_group","group"=>g,"qty"=>5)["ok"])}
ok("unknown group refused",!cmd("op"=>"give_group","group"=>"x")["ok"])
info=X.party_info[0]; tm=info["tm_ok"][0]
ok("TMs it can learn: "+info["tm_ok"].length.to_s,!tm.nil?)
mon.pbDeleteAllMoves; mon.pbLearnMove(33)
$log=[]; r=cmd("op"=>"teach_tm","pid"=>pid,"item"=>tm); ok("teach: "+r["msg"],r["ok"] && mon.knowsMove?($ItemData[item(tm)][ITEMMACHINE]) && have(tm)==1 && $log==["party","select0","end"])
ok("not twice",!cmd("op"=>"teach_tm","pid"=>pid,"item"=>tm)["ok"])
r=cmd("op"=>"forget_move","pid"=>pid,"index"=>0); ok("forget: "+r["msg"],mon.numMoves==1)
ok("keeps the last move",!cmd("op"=>"forget_move","pid"=>pid,"index"=>0)["ok"])
mon.hp=1; q=have("POTION"); r=cmd("op"=>"use_item","pid"=>pid,"item"=>"POTION")
ok("potion: "+r["msg"],r["ok"] && mon.hp==21 && have("POTION")==q-1)
mon.hp=mon.totalhp; q=have("POTION"); r=cmd("op"=>"use_item","pid"=>pid,"item"=>"POTION"); ok("full HP: "+r["msg"],have("POTION")==q)
$PokemonBag.pbStoreItem(item("SITRUSBERRY"),1); $PokemonBag.pbStoreItem(item("CHARCOAL"),1)
r=cmd("op"=>"give_item","pid"=>pid,"item"=>"CHARCOAL"); ok("hold: "+r["msg"],mon.item==item("CHARCOAL") && have("CHARCOAL")==0)
r=cmd("op"=>"take_item","pid"=>pid); ok("take: "+r["msg"],mon.item==0 && have("CHARCOAL")==1)
ok("TMs can't be held",!cmd("op"=>"give_item","pid"=>pid,"item"=>tm)["ok"])
$PokemonBag.pbStoreItem(item("REPEL"),1); $PokemonGlobal.repel=0; r=cmd("op"=>"use_item","item"=>"REPEL"); ok("repel from the bag: "+r["msg"],r["ok"] && $PokemonGlobal.repel==100)

# names
r=cmd("op"=>"nickname","pid"=>pid,"name"=>"Ren\303\251 the Second"); ok("nickname, cut after 11 letters",X.bin(mon.name)==X.bin("Ren\303\251 the Se"))
cmd("op"=>"nickname","pid"=>pid,"name"=>""); ok("empty = species name",mon.name==PBSpecies.getName(mon.species))
cmd("op"=>"nickname","pid"=>pid,"ingame"=>true); ok("typed in the game",mon.name=="Bob")

# evolving
def evo_mon(names)
  (1..PBSpecies.maxValue).each{|sp| pbGetEvolvedFormData(sp).each{|e| return [sp,e] if names.include?(PBEvolution::EVONAMES[e[0]]) && (yield e)}}
  nil
end
sp,e=evo_mon(["Item"]){|x| ItemHandlers.hasUseOnPokemonHandler(x[1])}
boxed=PokeBattle_Pokemon.new(sp,50,$Trainer); $PokemonStorage[2,3]=boxed; $PokemonBag.pbStoreItem(e[1],2); q=$PokemonBag.pbQuantity(e[1])
row=X.evo_info(boxed).find{|h| h["item_id"]==X.iid(e[1])}; ok("item_id for the app",row && row["ready"])
$cancel=false; r=cmd("op"=>"use_evo_item","pid"=>boxed.personalID,"item"=>X.iid(e[1])); ok("stone in the PC: "+r["msg"],boxed.species==e[2] && $PokemonBag.pbQuantity(e[1])==q-1)
ok("not again",!cmd("op"=>"use_evo_item","pid"=>boxed.personalID,"item"=>X.iid(e[1]))["ok"])
sp,e=evo_mon(["Trade","TradeSpecies"]){|x| true}
if sp
  t=PokeBattle_Pokemon.new(sp,50,$Trainer); $PokemonStorage[2,4]=t; r=cmd("op"=>"trade_evolve","pid"=>t.personalID); ok("trade: "+r["msg"],t.species==e[2])
end
sp,e=evo_mon(["TradeItem"]){|x| true}
if sp
  t=PokeBattle_Pokemon.new(sp,50,$Trainer); $PokemonStorage[2,5]=t
  ok("needs the item",!cmd("op"=>"trade_evolve","pid"=>t.personalID)["ok"])
  t.item=e[1]; $cancel=true; cmd("op"=>"trade_evolve","pid"=>t.personalID); ok("item stays if it didn't evolve",t.item==e[1])
  $cancel=false; r=cmd("op"=>"trade_evolve","pid"=>t.personalID); ok("trade with item: "+r["msg"],t.species==e[2] && t.item==0)
end
egg=PokeBattle_Pokemon.new(species("BIRBIE"),1,$Trainer); egg.eggsteps=500; $Trainer.party.push(egg)
ok("eggs can't learn",!cmd("op"=>"teach_tm","pid"=>egg.personalID,"item"=>tm)["ok"])
r=cmd("op"=>"hatch","pid"=>egg.personalID); ok("hatch: "+r["msg"],r["ok"] && !egg.egg? && $log.include?("hatch"))

# the queue
$busy=true; send_cmds({"id"=>1,"op"=>"hatch","pid"=>1}); ok("waits while an event runs",C.process_commands==false && File.exist?(C::CMD_FILE))
$busy=false; $log=[]; send_cmds({"id"=>1,"op"=>"pc_open"},{"id"=>2,"op"=>"pc_open"}); C.process_commands; ok("double tap opens the PC once",$log==["pc2"])
$in_pc=proc{ send_cmds({"id"=>7,"op"=>"pc_open"},{"id"=>8,"op"=>"heal"}); 60.times{Graphics.update}; $mid=answer; $left=File.exist?(C::CMD_FILE)}
cmd("op"=>"pc_open"); $in_pc=nil
ok("PC already open",$mid[0]["id"]==7 && $mid[0]["msg"]=="The PC is already open" && $left)
C.process_commands; ok("the rest runs afterwards",answer[0]["id"]==8 && answer[0]["ok"])
cmd("op"=>"pc_items"); ok("player isn't stuck after the item PC",$game_temp.message_window_showing==false)
ok("unknown command refused",!cmd("op"=>"clean_tms")["ok"])

# speed
[1,2,3,5].each do |s|
  cmd("op"=>"speed","value"=>s); $drawn=0; f=Graphics.frame_count; 60.times{Graphics.update}
  ok("speed "+s.to_s+"x",$drawn==60/s && Graphics.frame_count-f==60)
end
$scene=Anything.new; $drawn=0; 60.times{Graphics.update}; ok("normal speed on other screens",$drawn==60); $scene=Scene_Map.new
pbDownloadData("x"); ok("normal speed when it goes online",$GameSpeed==1)

# battle start: our hook and the one of Track both run
$Trainer.owned=[]
class PokeBattle_Battle; def __dshook_pbStartBattle(*a); $log.push("battle"); 1; end; end
class Viewport; attr_accessor :z; def dispose; end; end
class Font; attr_accessor :color; end
class Bitmap; def font; Font.new; end; def fill_rect(*a); end; def draw_text(*a); $log.push(a[4]); end; def dispose; end; end
class Sprite; attr_accessor :bitmap,:y,:opacity; def dispose; end; end
wild=PokeBattle_Pokemon.new(species("BIRBIE"),5)
bt.instance_variable_set("@party2",[wild]); bt.instance_variable_set("@party1",$Trainer.party); bt.instance_variable_set("@battlers",[]); bt.instance_variable_set("@internalbattle",true)
$log=[]; bt.pbStartBattle
ok("alert: "+field["alert"]["msg"],$log.length==2 && field["alert"]["kind"]=="new" && DualScreenBanner.visible?)
hunt=C.parse_json(File.open("DualScreen/hunt.json","rb"){|f| f.read}) rescue nil
ok("counted by the shiny counter",DualScreenTrack.data["hunt"]["total"]==1)

# files for the app
X.export_state(nil); C.export_editor
st=C.parse_json(File.open("DualScreen/state.json","rb"){|f| f.read}); ed=C.parse_json(File.open("DualScreen/editor.json","rb"){|f| f.read})
ok("state.json",st["features"].include?("field") && st["player"]["repel"]==100 && st["player"].has_key?("playtime") && st["bag"][0]["items"][0]["id"])
pot=ed["items"].find{|i| i["id"]=="POTION"}; t1=ed["items"].find{|i| i["id"]=="TM01"}
ok("editor.json",pot["useon"] && pot["hold"] && pot["fu"]==1 && t1["move"] && !t1["hold"])
ok("nothing in error.txt",!File.exist?("DualScreen/error.txt"))
puts File.open("DualScreen/error.txt"){|f| f.read(2500)} if File.exist?("DualScreen/error.txt")
puts RUBY_VERSION+": "+($fails==0 ? "all ok" : $fails.to_s+" failed")
exit($fails==0 ? 0 : 1)
