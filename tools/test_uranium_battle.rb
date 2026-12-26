# Compares the damage estimate and the catch chance of game/uranium/DualScreenBattle.rb with
# Uranium's own pbCalcDamage and pbThrowPokeBall, in random battles.
#   ruby tools/test_uranium_battle.rb <scripts> <folder with Data/> [battles] [seed]
load File.join(File.dirname(__FILE__),"test_uranium_env.rb")
plugins(PLUGINS[0,3])

class NullScene; def method_missing(n,*a); $msgs.push(a[0]) if n.to_s=~/Display/; $shakes=a[1] if n==:pbThrow; nil; end; def respond_to?(*a); true; end; end
class PokeBattle_Battle
  def pbDisplay(m); $msgs.push(m); end
  def pbDisplayEffect(*a); end
  def pbDisplayPaused(m); end
  def pbDisplayBrief(m); end
  def pbRandom(x); $roll ? [$roll,x-1].min : rand(x); end
end
class FakeTrainer
  attr_accessor :party,:id,:name,:owned,:seen,:numbadges
  def initialize; @id=1; @name="A"; @owned=[]; @seen=[]; @numbadges=0; end
  def language; 0; end
  def pokemonCount; 1; end
end
class Anything; def method_missing(*a); nil; end; end
$Trainer=FakeTrainer.new
$PokemonGlobal=Anything.new; $game_screen=Anything.new; $PokemonSystem=Anything.new; $PokemonTemp=PokemonTemp.new
$game_map=Class.new{ def map_id; 1; end }.new
$game_variables=Hash.new(0); $game_switches={}
$PokemonBag=PokemonBag.new

count=(ARGV[2]||1500).to_i; srand((ARGV[3]||1).to_i)
X=DualScreenExport; B=DualScreenBattle
def ids(mod); X.const_map(mod).keys.select{|v| v>0}.sort; end
ABIL=ids(PBAbilities); ITEMS=ids(PBItems).select{|i| $ItemData[i]}
MOVES=(1..PBMoves.maxValue).select{|m| (PBMoveData.new(m).basedamage>0 rescue false)}
def pick(a); a[rand(a.length)]; end
def chance(n); rand(n)==0; end
def mon(lv); PokeBattle_Pokemon.new(1+rand(PBSpecies.maxValue),lv); end
def eff(h,names,val=nil); names.each{|e| h[PBEffects.const_get(e)]=(val||1+rand(4)) if chance(12)}; end

# everything an object holds, one level deep
def snap(o)
  return o.inspect if o.is_a?(Array) || o.is_a?(Hash)
  o.instance_variables.sort.map do |v|
    x=o.instance_variable_get(v)
    x=x.map{|e| e.is_a?(Integer)||e==true||e==false||e.nil? ? e : e.object_id}.inspect if x.is_a?(Array)
    [v.to_s, (x.is_a?(Numeric)||x.is_a?(String)||x==true||x==false||x.nil?) ? x : x.object_id]
  end
end

same=0; immune=0; fixed=0; unknown={}; wrong=[]; touched=[]; errors=[]; blocked={}; broken={}; catches=0; catch_wrong=[]
count.times do
  p1=[mon(5+rand(96)),mon(20)]; p2=[mon(5+rand(96)),mon(20)]
  bt=PokeBattle_Battle.new(NullScene.new,p1,p2,$Trainer,nil)
  $Trainer.party=p1; $Trainer.numbadges=rand(9)
  bt.internalbattle=true; bt.doublebattle=chance(3)
  (bt.doublebattle ? [0,1,2,3] : [0,1]).each{|i| bt.battlers[i].pbInitialize((i%2==0 ? p1 : p2)[i/2],i/2,false)}
  u=bt.battlers[0]; t=bt.battlers[1]
  u,t=t,u if chance(2)
  [u,t].each do |b|
    b.ability=pick(ABIL) if !chance(4)
    b.item=pick(ITEMS) if !chance(3)
    b.status=rand(6) if chance(3)
    b.hp=1+rand(b.totalhp) if chance(2)
    (1..7).each{|s| b.stages[s]=rand(13)-6 if chance(4)}
    b.turncount=rand(7)
    eff(b.effects,[:Charge,:MagnetRise,:Telekinesis,:HealBlock,:Metronome])
    eff(b.effects,[:HelpingHand,:Minimize,:FlashFire,:MeFirst,:Electrify],true)
    eff(b.pbOwnSide.effects,[:Reflect,:LightScreen,:LuckyChant,:WaterSport,:MudSport])
  end
  bt.weather=pick([0,0,0,1,2,3,4,6,7,8,9,10]); bt.weatherduration=3
  eff(bt.field.effects,[:Gravity,:MagicRoom,:WonderRoom,:ElectricTerrain,:GrassyTerrain,:MistyTerrain])
  move=PokeBattle_Move.pbFromPBMove(bt,PBMove.new(pick(MOVES))); fn=move.function.to_i
  name=X.mid(move.id)+sprintf("(%X) ",fn)+[u,t].map{|b| X.const_map(PBAbilities)[b.ability].to_s+"/"+X.iid(b.item)}.join(" -> ")+" w"+bt.weather.to_s

  # the estimate may not change or show anything
  objs=[bt,bt.field,u,t,move,u.effects,t.effects,u.stages,t.stages,u.pbOwnSide.effects,t.pbOwnSide.effects,u.pokemon,t.pokemon]
  before=objs.map{|o| snap(o)}; $msgs=[]
  begin
    d=B.damage(bt,u,t,move); B.priority(u,move)
    info=X.battle_info(bt)
    errors.push("no extras: "+name) if info["v"]!=2 || info["foes"].any?{|f| !f["moves"] || !f["catch"] || !f["ability"]}
    X.json(info)
  rescue Exception=>e
    errors.push("#{name}: #{e.class} #{e.message} #{(e.backtrace||[])[0]}"); next
  end
  touched.push(name) if objs.map{|o| snap(o)}!=before || !$msgs.empty?

  # catching: a roll just over the limit gets no shakes, one just under it 4
  if chance(4)
    foe=bt.battlers[1]; ball=pick(ITEMS.select{|i| pbIsPokeBall?(i) && !["PARKBALL","DREAMBALL"].include?(X.iid(i))})   # those two crash in the game
    pct=B.catch_pct(bt,foe,ball)
    if pct<100
      edge=proc{|v| ([v,0].max/100.0)**0.25*65536}      # pct is rounded to 0.1
      got=[edge.call(pct+0.06)+2,edge.call(pct-0.06)-2].map do |r|
        $roll=[r.round,0].max; $shakes=nil
        class << bt; def pbStorePokemon(*a); end; def pbGainEXP; end; end
        (bt.pbThrowPokeBall(1,ball) rescue nil)
        $roll=nil
        $shakes
      end
      catches+=1
      right=(pct<0.1 ? got[0]==0 : got==[0,4])
      catch_wrong.push("#{X.iid(ball)} on #{X.sid(foe.species)} #{pct}% -> #{got.inspect}") if !right
      next
    end
  end

  if d.nil?
    unknown[fn]=true; next
  end
  if [0x6A,0x6B,0x6C,0x6D].include?(fn) && !d["immune"]
    fixed+=1; next
  end
  type,boosted=B.move_type(move,u,t); tm=B.typemod(bt,move,type,u,t); crit=B.always_crit?(move,u,t)
  est=d["immune"] ? [0,0] : [85,100].map{|r| B.one_hit(bt,move,u,t,r,tm,type,boosted,crit,(fn==0xBF ? move.basedamage : nil))}

  # the game's own answer: first whether it hits at all, then the damage
  real=[]
  begin
    [0,15].each do |r|
      keep=[u,t].map{|b| [b.stages.dup,b.effects.dup,b.hp,b.item,b.type1,b.type2,b.type3]}; f=bt.field.effects.dup
      $roll=r; $crit=crit
      stop=!(u.pbSuccessCheck(move,u,t,false) rescue true)
      stop||=t.hasWorkingAbility(:SOUNDPROOF) && move.isSoundBased? && !u.hasBypassingAbility   # checked in pbUseMove
      if stop
        real.push(:blocked)
      else
        t.damagestate.reset; t.damagestate.critical=crit
        class << move; def pbIsCritical?(*a); $crit; end; end
        move.pbOnStartUse(u) if fn==0xBF
        n=move.pbCalcDamage(u,t)
        real.push(t.damagestate.typemod==0 ? 0 : n)
      end
      [u,t].each_with_index do |b,i|
        s=keep[i]
        b.instance_variable_set("@stages",s[0]); b.instance_variable_set("@effects",s[1])
        b.hp=s[2]; b.item=s[3]; b.type1=s[4]; b.type2=s[5]; b.type3=s[6]
      end
      bt.field.instance_variable_set("@effects",f)
    end
  rescue Exception=>e
    key=e.message[0,60]+" "+(e.backtrace||[])[0].to_s[/[^\/]*\z/]     # crashes in the game itself
    broken[key]=(broken[key]||0)+1; next
  ensure
    $roll=nil
  end
  if d["immune"]
    immune+=1
    real.all?{|v| v==0 || v==:blocked} ? same+=1 : wrong.push(name+" immune, real "+real.inspect)
  elsif real.include?(:blocked)
    blocked[sprintf("%X",fn)]=true      # Fake Out after the first turn, Snore while awake...
  elsif est==real then same+=1
  else wrong.push(name+" estimate "+est.inspect+" real "+real.inspect)
  end
end

puts RUBY_VERSION+": "+count.to_s+" battles, "+same.to_s+" the same ("+immune.to_s+" immune), "+fixed.to_s+" fixed damage, "+catches.to_s+" catches"
puts "no estimate: "+unknown.keys.sort.map{|k| sprintf("%X",k)}.join(" ")
puts "fail condition of the move: "+blocked.keys.sort.join(" ")
broken.each{|k,v| puts "crashes in the game: "+v.to_s+"x "+k}
[["damage is the same",wrong],["nothing changed in the battle",touched],["no errors",errors],["catch chance is the same",catch_wrong]].each do |w,list|
  ok(w,list.empty?)
  list[0,4].each{|l| puts "       "+l}
end
ok("nothing in error.txt",!File.exist?("DualScreen/error.txt"))
puts File.open("DualScreen/error.txt"){|f| f.read(1500)} if File.exist?("DualScreen/error.txt")
exit($fails==0 ? 0 : 1)
