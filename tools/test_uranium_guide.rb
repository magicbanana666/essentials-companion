# Builds the region guide and the Pokedex data from Uranium's real maps and data files.
#   ruby tools/test_uranium_guide.rb <scripts> <folder with Data/> [copy the json files here]
load File.join(File.dirname(__FILE__),"test_uranium_env.rb")
class FakeTrainer
  attr_accessor :party,:id,:name,:owned,:seen,:badges,:money
  def initialize; @id=1; @name="A"; @owned=[]; @seen=[]; @badges=[false]*8; @money=0; @party=[]; end
  def method_missing(*a); 0; end
end
class Global; attr_accessor :visitedMaps,:repel; def method_missing(*a); nil; end; end
class GMap; def map_id; 30; end; def width; 20; end; def height; 20; end; end
class Player; def x; 1; end; def y; 1; end; def moving?; false; end; def method_missing(*a); nil; end; end
$Trainer=FakeTrainer.new; $PokemonGlobal=Global.new; $game_map=GMap.new; $game_player=Player.new
$PokemonTemp=PokemonTemp.new; $PokemonBag=PokemonBag.new; $PokemonStorage=nil
$game_switches=Hash.new(false); $game_variables=Hash.new(0); $game_self_switches=Hash.new(false)
infos=load_data("Data/MapInfos.rxdata"); $infos=infos
def pbGetMapNameFromId(id); n=pbGetMessage(MessageTypes::MapNames,id); n.to_s.empty? && $infos[id] ? $infos[id].name : n; end
plugins(PLUGINS)
P=DualScreenProgress; T=DualScreenTrack
def read(f); DualScreenCheats.parse_json(File.open("DualScreen/"+f,"rb"){|h| h.read}); end

t0=Time.now
P.start_build
steps=0
while !P.instance_variable_get("@built") && steps<100000
  P.build_step; steps+=1
end
P.export
puts "guide: "+steps.to_s+" steps, "+(Time.now-t0).round.to_s+"s"
ix=read("progress_index.json"); maps=ix["maps"]
kinds=Hash.new(0); names=[]; bad=[]
maps.each do |id,m|
  (m["ev"]||[]).each{|e| kinds[e["k"]||e["t"]]+=1}
  (m["im"]||[]).each{|e| names.push([e["it"],e["nm"]||e["n"],id]); bad.push([id,e["it"]]) if DualScreenExport.const_id(PBItems,e["it"].to_s)<=0}
end
puts maps.length.to_s+" maps, events: "+kinds.inspect+", important items: "+names.length.to_s
ok("every important item exists",bad.empty?); p bad[0,5] if !bad.empty?
bosses=ix["bosses"]||[]
puts "bosses: "+bosses.map{|b| (b["n"]||b["name"]).to_s}.join(", ")
ok("found bosses",bosses.length>=8)

t0=Time.now; steps=0
while !T.instance_variable_get("@dex_done") && steps<200000
  T.dex_step; steps+=1
end
puts "dex: "+steps.to_s+" steps, "+(Time.now-t0).round.to_s+"s"
dex=read("dex.json"); mons=dex["mons"]||dex["species"]||dex.values.find{|v| v.is_a?(Hash)&&v.length>100}
ok("all species in the dex",mons && mons.length==PBSpecies.maxValue)
puts "Birbie: "+DualScreenExport.json(mons["BIRBIE"])[0,600]

DualScreenExport.export_static; DualScreenExport.export_state(nil)
ok("nothing in error.txt",!File.exist?("DualScreen/error.txt"))
puts File.open("DualScreen/error.txt"){|f| f.read(2500)} if File.exist?("DualScreen/error.txt")
if ARGV[2]
  Dir["DualScreen/*.json"].each{|f| File.open(ARGV[2]+"/"+File.basename(f),"wb"){|o| o.write(File.open(f,"rb"){|h| h.read})}}
end
puts RUBY_VERSION+": "+($fails==0 ? "all ok" : $fails.to_s+" failed")
exit($fails==0 ? 0 : 1)
