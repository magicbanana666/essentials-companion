# Stub test for game/fireash/WideScreen.rb (no game needed):
#   java -jar jruby.jar tools/test_widescreen.rb
require "tmpdir"
GAME = File.expand_path("../game/fireash", __dir__)
Dir.chdir(Dir.mktmpdir)

module Settings; SCREEN_WIDTH = 512; SCREEN_HEIGHT = 384; end
class Rect
  attr_accessor :x, :y, :width, :height
  def initialize(x = 0, y = 0, w = 0, h = 0); set(x, y, w, h); end
  def set(x, y, w, h); @x, @y, @width, @height = x, y, w, h; end
end
class Color; def initialize(*a); end; end
class Table
  attr_reader :xsize, :ysize, :zsize
  def initialize(x, y, z); @xsize, @ysize, @zsize = x, y, z; @d = Array.new(x * y * z, 0); end
  def [](x, y, z); return nil if x < 0 || y < 0 || x >= @xsize || y >= @ysize; @d[x + y * @xsize + z * @xsize * @ysize]; end
  def []=(x, y, z, v); @d[x + y * @xsize + z * @xsize * @ysize] = v; end
end
class Bitmap
  attr_reader :width, :height
  def initialize(w = 1, h = 1); @width, @height = w, h; end
  def fill_rect(*a); end
  def get_pixel(x, y); $tile_color; end
  def disposed?; false; end
  def dispose; end
end
class Sprite
  attr_accessor :bitmap, :z, :x, :y, :zoom_x, :zoom_y, :visible, :viewport
  def initialize(vp = nil); @viewport = vp; @visible = true; end
  def disposed?; false; end
  def dispose; end
end
PxColor = Struct.new(:red, :green, :blue, :alpha)
module RPG; module Cache; def self.tileset(n); Bitmap.new(256, 1024); end; end; end
class Tone; def initialize(*a); end; end
class Viewport
  attr_accessor :rect, :z, :color
  def initialize(*a)
    @rect = a[0].is_a?(Rect) ? a[0] : Rect.new(*(a.empty? ? [0, 0, Graphics.width, 384] : a))
  end
  def disposed?; @d; end
  def dispose; @d = true; end
end
module Graphics
  @w = 512
  def self.width; @w; end
  def self.height; 384; end
  def self.resize_screen(w, h); @w = w; end
  def self.frame_count; 0; end
end
class Game_Map; TILE_WIDTH = 32; X_SUBPIXELS = 4; attr_accessor :display_x, :data, :map_id; def tileset_name; 'x'; end; end
class Game_Player; attr_accessor :x, :y; end
class Spriteset_Map
  @@viewport0 = Viewport.new(0, 0, 512, 384); @@viewport1 = Viewport.new(0, 0, 512, 384); @@viewport3 = Viewport.new(0, 0, 512, 384)
  def update; $map_width_seen = Graphics.width; end
end
class Spriteset_Global; @@viewport2 = Viewport.new(0, 0, 512, 384); end
class Scene_Map; def update; end; end
class Scene_Intro; def main; end; end
class Sprite_Picture; def update; end; end
class CustomTilemap; def initialize(*a); end; end
class PokeBattle_Scene; def pbCreateBackdropSprites; end; end
def pbFadeOutIn(*a); yield; end
def pbFadeOutInWithUpdate(*a); yield; end
def pbBattleAnimation(*a); yield; end
def pbSceneStandby; yield; end
def pbUpdateSceneMap; $ss.update; end
def pbScrollMap(*a); $scroll_width = Graphics.width; end
class PokemonMartScreen
  def pbBuyScreen
    pbScrollMap(6, 5, 5)
    $mart_gw = Graphics.width
    $mart_vp = Viewport.new(0, 0, Graphics.width, Graphics.height)
    pbUpdateSceneMap
    :bought
  end
  def pbSellScreen
    pbFadeOutIn { $sell_gw = Graphics.width }
    :sold
  end
end

# Real ThreeBallDown transition from the extracted game scripts (not in git)
TRANS_SRC = File.join(GAME, "../src/scripts/0098_Transitions.rb")
if File.exist?(TRANS_SRC)
  src = File.read(TRANS_SRC)
  body = src[/^  class ThreeBallDown\s.*?(?=^  #====)/m]
  module Transitions; end
  Transitions.module_eval(body)
  class Sprite
    attr_accessor :ox, :oy
    attr_writer :angle
    def angle; @angle || 0; end
    def zoom_x; @zoom_x || 1.0; end
    def zoom_y; @zoom_y || 1.0; end
  end
  module RPG; module Cache; def self.transition(n); n == "black_square" ? Bitmap.new(64, 64) : Bitmap.new(32, 32); end; end; end
  def Graphics.snap_to_bitmap; Bitmap.new(@w, 384); end
end
# Transition safety net: a transition that fails to build / to animate
module DualScreenExport; DIR = "DualScreen" unless const_defined?(:DIR); end
module Transitions
  class Broken
    def initialize(d); @vp = Viewport.new(0, 0, 10, 10); $broken_vp = @vp; raise TypeError, "boom"; end
    def update; end
  end
  class BadUpdate
    def initialize(d); @viewport = Viewport.new(0, 0, 10, 10); $bad_vp = @viewport; end
    def disposed?; @disposed; end
    def dispose; @disposed = true; end
    def update; nil + 1; end
  end
end
module Graphics
  @@transition = nil
  def self.judge_special_transition(d, f)
    case f
    when "broken"    then @@transition = Transitions::Broken.new(d)
    when "badupdate" then @@transition = Transitions::BadUpdate.new(d)
    else return false
    end
    true
  end
  def self.current_transition; @@transition; end
end
load File.join(GAME, "WideScreen.rb")

def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

$scene = Scene_Map.new
$game_map = Game_Map.new; $game_map.display_x = 0
$ss = Spriteset_Map.new
$scene.update
check "overworld is wide", Graphics.width == 682

r = PokemonMartScreen.new.pbBuyScreen
check "buy returns original value", r == :bought
check "map scroll sees real width", $scroll_width == 682
check "mart lays out at 512", $mart_gw == 512
check "mart viewport centred", $mart_vp.rect.x == 85 && $mart_vp.rect.width == 512
check "map spriteset keeps real width inside the mart", $map_width_seen == 682
check "dim viewports removed afterwards", WideScreen.instance_variable_get(:@fill).nil?
check "back to wide after buying", Graphics.width == 682 && !WideScreen.pillar?

check "sell returns original value", PokemonMartScreen.new.pbSellScreen == :sold
check "sell (bag) at 512", $sell_gw == 512
check "still wide after selling", Graphics.width == 682 && WideScreen.instance_variable_get(:@depth) == 0

# A mart opened from inside a menu (already 4:3) changes nothing
pbFadeOutIn { PokemonMartScreen.new.pbBuyScreen; check "nested mart inside menu stays 512", $mart_gw == 512 && $mart_vp.rect.x == 0 }
check "wide again after menu", Graphics.width == 682

# exceptions inside the mart still restore everything
class PokemonMartScreen; def boom; WideScreen.centered { raise "x" }; end; end
begin; PokemonMartScreen.new.boom; rescue RuntimeError; end
check "state restored after exception", !WideScreen.pillar? && WideScreen.instance_variable_get(:@depth) == 0 && Graphics.width == 682

# --- room mask: map like Fire Ash's mart map (rooms 11 wide, 8 black filler columns between)
$tile_color = PxColor.new(0, 0, 0, 255)
t = Table.new(60, 20, 3)
60.times { |x| 20.times { |y| t[x, y, 0] = 409 } }
[0, 19, 38].each { |rx| (rx...rx + 11).each { |x| (3..10).each { |y| t[x, y, 0] = 416; t[x, y, 1] = (x == rx + 2 ? 390 : 0) } } }
$game_map.data = t; $game_map.map_id = 971
$game_player = Game_Player.new; $game_player.x = 24; $game_player.y = 6
$game_map.display_x = (24 * 32 + 16 - 341) * 4
WideScreen::RoomMask.update
sp = WideScreen::RoomMask.instance_variable_get(:@sprites)
box = WideScreen::RoomMask.instance_variable_get(:@box)
check "room found", box == [19, 3, 29, 10]
left = 19 * 32 - (24 * 32 + 16 - 341)
check "left mask covers up to room start", sp[0].visible && (sp[0].zoom_x * 16).round == left
check "right mask starts at room end", sp[1].visible && sp[1].x == 30 * 32 - (24 * 32 + 16 - 341)
check "right mask reaches screen edge", (sp[1].x + sp[1].zoom_x * 16).round == 682
# outdoor-like: same layout but the common tile is bright grass -> no mask
$tile_color = PxColor.new(80, 160, 60, 255)
$game_map.map_id = 5
WideScreen::RoomMask.update
check "no mask on maps without a black filler", !sp[0].visible && !sp[1].visible
# Viridian City bug: JoiPlay reads the (tall) tileset as transparent, grass is
# the most common tile, player on a 1-wide path of another tile -> no mask
$tile_color = PxColor.new(0, 0, 0, 0)
v = Table.new(60, 50, 3)
60.times { |x| 50.times { |y| v[x, y, 0] = 387 } }
60.times { |x| [0, 49].each { |y| v[x, y, 1] = 500 } }   # tree line top/bottom
50.times { |y| v[30, y, 0] = 400 }                       # 1-wide path
$game_map.data = v; $game_map.map_id = 43
$game_player.x = 30; $game_player.y = 20
WideScreen::RoomMask.update
check "unreadable tileset, no full filler column -> no mask (Viridian)", !sp[0].visible && !sp[1].visible
# same packed-interior map with unreadable pixels still gets its mask
$game_map.data = t; $game_map.map_id = 973
$game_player.x = 24; $game_player.y = 6
WideScreen::RoomMask.update
check "unreadable tileset, packed interiors -> mask still works", sp[0].visible && sp[1].visible
# tiny "room" (2 wide) is never masked
$tile_color = PxColor.new(0, 0, 0, 255)
s2 = Table.new(40, 20, 3)
40.times { |x| 20.times { |y| s2[x, y, 0] = 409 } }
(10..11).each { |x| (2..17).each { |y| s2[x, y, 0] = 416 } }
$game_map.data = s2; $game_map.map_id = 974
$game_player.x = 10; $game_player.y = 5
WideScreen::RoomMask.update
check "2-wide strip is not a room", !sp[0].visible && !sp[1].visible
# outdoor map (metadata) never masked, even with a black filler
module GameData; class MapMetadata
  Struct.new("MdStub", :outdoor_map)
  def self.try_get(id); id == 975 ? Struct::MdStub.new(true) : nil; end
end; end
$game_map.data = t; $game_map.map_id = 975
$game_player.x = 24; $game_player.y = 6
WideScreen::RoomMask.update
check "outdoor map -> no mask", !sp[0].visible && !sp[1].visible
$game_map.map_id = 976
WideScreen::RoomMask.update
check "indoor map with metadata -> mask", sp[0].visible && sp[1].visible
$game_player.x = 24; $game_player.y = 6
# 4:3 -> no mask
$tile_color = PxColor.new(0, 0, 0, 255); $game_map.map_id = 972
WideScreen.apply(512)
WideScreen::RoomMask.update
check "no mask at 4:3", !sp[0].visible && !sp[1].visible
WideScreen.apply(682)
if defined?(Transitions::ThreeBallDown)
  WideScreen.apply(682)
  t = Transitions::ThreeBallDown.new(50)
  bs = t.instance_variable_get(:@blacksprites)
  check "ThreeBallDown builds at 682 wide", !t.disposed?
  check "ThreeBallDown tiles cover full width", bs.map { |b| b.x + 64 }.max >= 682
  check "ThreeBallDown frames all set", t.instance_variable_get(:@frame).all? { |f| f.is_a?(Integer) }
  check "Graphics.width back to 682", Graphics.width == 682
  51.times { t.update }
  check "ThreeBallDown runs to the end", t.disposed?
  WideScreen.apply(512)
  check "ThreeBallDown still fine at 512", Transitions::ThreeBallDown.new(50).instance_variable_get(:@blacksprites).length == 48
  WideScreen.apply(682)
end
check "broken transition build -> no crash, plain fade", Graphics.judge_special_transition(10, "broken") == false
check "broken transition's viewport cleaned up", $broken_vp.disposed?
check "broken transition logged", File.read("DualScreen/widescreen_error.txt").include?("boom")
check "good transition still works", Graphics.judge_special_transition(10, "badupdate") == true
t = Graphics.current_transition
t.update
check "failing transition update -> disposed, no crash", t.disposed? && $bad_vp.disposed?
check "viewports untracked afterwards", WideScreen.tracked_viewports.nil?
puts "ALL OK"
