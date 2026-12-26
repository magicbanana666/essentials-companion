# Loads Uranium's own scripts and data for the test_uranium_* tests, with the RGSS classes
# faked. They're not in this repo, so give the folders:
#   ruby tools/test_uranium_xxx.rb <scripts as 0085_Name.rb files> <folder with Data/>
# Works on JRuby 1.7 with --1.8 (what the game uses) and on Ruby 3.1.
SC=(ARGV[0]||"").gsub("\\","/"); DP=(ARGV[1]||"").gsub("\\","/")
if !File.exist?(DP+"/Data/dexdata.dat") || Dir[SC+"/0085*.rb"].empty?
  puts "skipped: needs the Uranium scripts and data"; exit
end
REPO=File.expand_path(File.join(File.dirname(__FILE__),".."))
require "zlib"
$DEBUG=false
class Object; def self.const_missing(n); raise NameError,"uninitialized constant #{n}" if !$stubbing; c=Class.new; Object.const_set(n,c); c; end; end
class Win32API; def initialize(*a); end; def call(*a); 0; end; end
class Table; def self._load(s); t=new(1); t; end; def initialize(*a); end; end
class Color; attr_accessor :a; def initialize(*a); @a=a; end; def self._load(s); new; end; end
class Tone; def initialize(*a); end; def self._load(s); new; end; end
class Rect; def initialize(*a); end; end
class Sprite; def initialize(*a); end; end
class Bitmap; def initialize(*a); end; end
class Viewport; def initialize(*a); end; end
class Font; def initialize(*a); end; class << self; attr_accessor :default_name,:default_size; end; end
module Graphics; @fc=0; class << self; attr_accessor :frame_count, :frame_rate; def update; $drawn=($drawn||0)+1; @fc=0 if !@fc; self.frame_count+=1; end; def width;512;end; def height;384;end; def transition(*a);end; def freeze;end; def frame_reset;end; end; self.frame_count=0; self.frame_rate=40; end
module Input; DOWN=2;LEFT=4;RIGHT=6;UP=8;A=11;B=12;C=13;X=14;Y=15;Z=16;L=17;R=18;SHIFT=21;CTRL=22;ALT=23;F5=25;F6=26;F7=27;F8=28;F9=29; class << self; def update; end; def press?(k); false; end; def trigger?(k); false; end; def repeat?(k); false; end; end; end
module Audio; class << self; def method_missing(*a); end; end; end
def load_data(f); File.open(DP+"/"+f,"rb"){|h| Marshal.load(h)}; end
module RPG
  class MapInfo; attr_accessor :name,:parent_id,:order,:expanded,:scroll_x,:scroll_y; end
  class Map; attr_accessor :tileset_id,:width,:height,:autoplay_bgm,:bgm,:autoplay_bgs,:bgs,:encounter_list,:encounter_step,:data,:events; end
  class AudioFile; attr_accessor :name,:volume,:pitch; end
  class MoveRoute; attr_accessor :repeat,:skippable,:list; end
  class MoveCommand; attr_accessor :code,:parameters; end
  class EventCommand; attr_accessor :code,:indent,:parameters; end
  class Event; attr_accessor :id,:name,:x,:y,:pages
    class Page; attr_accessor :condition,:graphic,:move_type,:move_speed,:move_frequency,:move_route,:walk_anime,:step_anime,:direction_fix,:through,:always_on_top,:trigger,:list
      class Condition; attr_accessor :switch1_valid,:switch2_valid,:variable_valid,:self_switch_valid,:switch1_id,:switch2_id,:variable_id,:variable_value,:self_switch_ch; end
      class Graphic; attr_accessor :tile_id,:character_name,:character_hue,:direction,:pattern,:opacity,:blend_type; end
    end
  end
end
$stubbing=true
def scr(n); f=Dir[SC+"/#{n}*.rb"][0]; src=File.open(f,"rb"){|h|h.read}
  src = src.gsub(/^\s*require .*/,"")
  begin; eval(src,TOPLEVEL_BINDING,File.basename(f)); rescue Exception=>e; $loaderr=($loaderr||[]).push("#{n}: #{e.message[0,140]}"); end
end
%w[0002 0003 0014 0042 0043 0044 0045 0051 0069 0070 0071 0072 0073 0074 0075 0076 0078 0079 0080 0081 0082 0170 0175].each{|n| scr n}
def pbRgssOpen(f,m=nil); h=File.open(DP+"/"+f,"rb"); return h if !block_given?; begin; yield h; ensure; h.close; end; end
def pbRgssExists?(f); File.exist?(DP+"/"+f); end
load_data("Data/Constants.rxdata").each{|s| next if !s; eval(Zlib::Inflate.inflate(s[2]),nil,s[1]) }
module Events; @h={}; def self.method_missing(n,*a); n=n.to_s; n =~ /=\z/ ? (@h[n.chop]=a[0]) : (@h[n]||=Event.new); end; end
def pbPokemonMart(*a); end
%w[0083 0084 0085 0086 0087 0088 0097 0100 0104 0105 0107 0110 0114 0115 0117 0118 0119 0120 0122 0123 0124 0125 0142 0143 0183 0217 0220 0239 0130 0140].each{|n| scr n}
def load_data(f); File.open(DP+"/"+f,"rb"){|h| Marshal.load(h)}; end
def pbRgssOpen(f,m=nil); h=File.open(DP+"/"+f,"rb"); return h if !block_given?; begin; yield h; ensure; h.close; end; end
$stubbing=false
$ItemData=readItemList("Data/items.dat")
module Kernel; def self.pbRgssOpen(f,m=nil); h=File.open(DP+"/"+f,"rb"); begin; yield h; ensure; h.close; end; end; end
MessageTypes.loadMessageFile("Data/messages.dat")
module Kernel; def self.pbMessage(*a); 0; end; end
def pbGetTimeNow; Time.now; end
class PBDayNight; class << self; def isNight?(*a); false; end; def isDay?(*a); true; end; def isMorning?(*a); false; end; end; end
if RUBY_VERSION>="1.9"    # the game expects str[i] to be a number
  class StringInput; alias __getc getc; def getc; c=__getc; c.is_a?(String) ? c.ord : c; end; end
end
def pbSeenForm(*a); end
class PokemonTemp; attr_accessor :encounterType; end

# all plugins in the order of tools/uranium_install.py, in an empty folder
require "tmpdir"
$stubbing=true
Scene_Map; PokemonStorageScene; Game_Event; Game_Player; Game_Map; Interpreter; PokeBattle_Scene
$stubbing=false
class Scene_Map; def update; end; end
class PokemonStorageScene; def pbStartBox(*a); end; def pbUpdateOverlay(*a); end; def pbCloseBox(*a); end; end
def pbBattleOnStepTaken; $stepped=true; end
def pbDownloadData(*a); ""; end
def pbPostData(*a); ""; end
class Object; public :pbBattleOnStepTaken, :pbPostData; private :pbDownloadData; end     # both happen
Dir.chdir(defined?(Dir.mktmpdir) ? Dir.mktmpdir : Dir.tmpdir)
def plugins(names); names.each{|f| load REPO+"/game/"+f+".rb" }; end
PLUGINS=["uranium/DualScreenCompanion","uranium/DualScreenBattle","uranium/DualScreenField","shared/DualScreenProgress",
         "shared/DualScreenTrack","shared/DualScreenRebattle","shared/DualScreenItems"]

$fails=0
def ok(what,cond); puts((cond ? "ok   " : "FAIL ")+what); $fails+=1 if !cond; end
