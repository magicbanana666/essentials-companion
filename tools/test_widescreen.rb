# Tests WideScreen.rb with a fake game.
# java -jar jruby.jar tools/test_widescreen.rb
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
  attr_accessor :name
  def fill_rect(*a); end
  def blt(*a); ($blts ||= []) << a; end
  def stretch_blt(r, src, s); @name ||= src.name; end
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
class Scene_Map; def update; end; def transfer_player(*a); $transfer_w = Graphics.width; end; end
class Scene_Intro; def main; end; end
class Sprite_Picture; def update; end; end
class CustomTilemap; def initialize(*a); end; end
class PokeBattle_Scene; def pbCreateBackdropSprites; end; end
def pbFadeOutIn(*a); yield; end
def pbFadeOutInWithUpdate(*a); yield; end
def pbBattleAnimation(*a); $intro.call if $intro; yield; end
def pbHiddenMoveAnimation(*a); $fly_bg = RPG::Cache.picture("hiddenMovebg"); $fly_w = $fly_bg.width; true; end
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

# the real ThreeBallDown from the game scripts (not in git)
TRANS_SRC = ENV["FA_TRANSITIONS"] || File.join(GAME, "../src/scripts/0098_Transitions.rb")
if File.exist?(TRANS_SRC)
  src = File.read(TRANS_SRC).gsub("\r\n", "\n")
  body = %w[SnakeSquares DiagonalBubble RisingSplash TwoBallPass SpinBallSplit ThreeBallDown BallDown WavyThreeBallUp WavySpinBall FourBallBurst].map { |c|
    src[/^  class #{c}\s.*?^  end$/m] }.join("\n")
  module Transitions; end
  Transitions.module_eval(body)
  class Sprite
    attr_accessor :ox, :oy
    attr_writer :angle
    attr_accessor :opacity
    def src_rect; @src_rect ||= Rect.new; end
    attr_writer :src_rect
    def angle; @angle || 0; end
    def zoom_x; @zoom_x || 1.0; end
    def zoom_y; @zoom_y || 1.0; end
  end
  module RPG; module Cache; 
    SIZES = { "black_square" => [64, 64], "ball_small" => [128, 128], "ball_large" => [256, 256], "black_half" => [512, 192],
              "black_curve" => [512, 96], "water_1" => [640, 640], "water_2" => [512, 640], "vsFlash" => [512, 384],
              "vsBar_RIVAL1" => [256, 128], "vsTrainer_RIVAL1" => [278, 128],
              "black_wedge_1" => [384, 192], "black_wedge_2" => [256, 512], "black_wedge_3" => [384, 192], "black_wedge_4" => [256, 512] }
    def self.transition(n); b = Bitmap.new(*SIZES[n]); b.name = n; b; end
  end; end
  def Graphics.snap_to_bitmap; Bitmap.new(@w, 384); end
end
module RPG; module Cache; def self.picture(n); Bitmap.new(512, 160); end; end; end
# transitions that break while building or playing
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

# a mart opened from a menu (already 4:3) changes nothing
pbFadeOutIn { PokemonMartScreen.new.pbBuyScreen; check "nested mart inside menu stays 512", $mart_gw == 512 && $mart_vp.rect.x == 0 }
check "wide again after menu", Graphics.width == 682

# errors in the mart still put everything back
class PokemonMartScreen; def boom; WideScreen.centered { raise "x" }; end; end
begin; PokemonMartScreen.new.boom; rescue RuntimeError; end
check "state restored after exception", !WideScreen.pillar? && WideScreen.instance_variable_get(:@depth) == 0 && Graphics.width == 682

# room mask, map like Fire Ash's marts: rooms 11 wide, 8 black columns between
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
# same map but the common tile is bright grass: no mask
$tile_color = PxColor.new(80, 160, 60, 255)
$game_map.map_id = 5
WideScreen::RoomMask.update
check "no mask on maps without a black filler", !sp[0].visible && !sp[1].visible
# Viridian City bug: tall tileset reads as transparent, grass is the most common tile
# and the player is on a path 1 wide. No mask.
$tile_color = PxColor.new(0, 0, 0, 0)
v = Table.new(60, 50, 3)
60.times { |x| 50.times { |y| v[x, y, 0] = 387 } }
60.times { |x| [0, 49].each { |y| v[x, y, 1] = 500 } }   # tree line top/bottom
50.times { |y| v[30, y, 0] = 400 }                       # 1-wide path
$game_map.data = v; $game_map.map_id = 43
$game_player.x = 30; $game_player.y = 20
WideScreen::RoomMask.update
check "unreadable tileset, no full filler column -> no mask (Viridian)", !sp[0].visible && !sp[1].visible
# packed rooms with unreadable pixels still get their mask
$game_map.data = t; $game_map.map_id = 973
$game_player.x = 24; $game_player.y = 6
WideScreen::RoomMask.update
check "unreadable tileset, packed interiors -> mask still works", sp[0].visible && sp[1].visible
# a room 2 wide is never masked
$tile_color = PxColor.new(0, 0, 0, 255)
s2 = Table.new(40, 20, 3)
40.times { |x| 20.times { |y| s2[x, y, 0] = 409 } }
(10..11).each { |x| (2..17).each { |y| s2[x, y, 0] = 416 } }
$game_map.data = s2; $game_map.map_id = 974
$game_player.x = 10; $game_player.y = 5
WideScreen::RoomMask.update
check "2-wide strip is not a room", !sp[0].visible && !sp[1].visible
# outdoor maps are never masked, even with black tiles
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
# no mask at 4:3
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
if defined?(Transitions::SnakeSquares)
  # how much of the width the black parts cover in the last frame
  cover = lambda do |t|
    sp = %w[@sprites @blacksprites @blacksprite].map { |v| t.instance_variable_get(v) }.flatten.compact
    sp = sp.select { |s| s.bitmap.name.to_s =~ /black/ && s.visible != false }
    full = sp.map { |s| x = (s.x || 0) - (s.ox || 0) * s.zoom_x; [x, x + s.bitmap.width * s.zoom_x] }.sort
    reach = 0.0
    full.each { |a, b| reach = [reach, b].max if a <= reach + (reach == 0 ? Graphics.width * 0.03 : 1.5) }   # WavySpinBall ends at 96%
    reach
  end
  build = { "SnakeSquares" => [], "DiagonalBubble" => [3], "RisingSplash" => [], "TwoBallPass" => [], "SpinBallSplit" => [],
            "BallDown" => [], "WavyThreeBallUp" => [], "WavySpinBall" => [], "FourBallBurst" => [] }
  [512, 682].each do |w|
    build.each do |c, args|
      WideScreen.apply(w)
      got = nil
      $intro = lambda do
        t = Transitions.const_get(c).new(50, *args)
        50.times { t.update }
        got = cover.call(t)
        t.update
        raise "#{c} did not end" if !t.disposed?
      end
      pbBattleAnimation { }
      check "#{c} covers #{w} (#{got.round})", got >= w * 0.97
    end
  end
  raw = Transitions::BallDown.new(50)
  50.times { raw.update }
  check "without the wide pictures the right side stays open", cover.call(raw) == 512
  $intro = lambda { $pics = %w[vsFlash vsBar_RIVAL1 vsTrainer_RIVAL1].map { |n| RPG::Cache.transition(n) } }
  WideScreen.apply(682)
  pbBattleAnimation { $in_battle = RPG::Cache.transition("vsFlash").width }
  check "VS intro pictures fit", $pics.map(&:width) == [682, 512, 341]
  check "pictures are only changed during the intro", $in_battle == 512 && RPG::Cache.transition("vsFlash").width == 512
  $intro = nil
end
pbHiddenMoveAnimation(1)
check "Fly bar is as wide as the screen", $fly_w == 682
check "other pictures stay as they are", RPG::Cache.picture("hiddenMovebg").width == 512
pbFadeOutIn { $scene.transfer_player; $after_w = Graphics.width }
check "a map change in a fade is built at full width", $transfer_w == 682 && $after_w == 682
check "still wide and balanced afterwards", Graphics.width == 682 && WideScreen.instance_variable_get(:@depth) == 0
pbFadeOutIn { $menu_w = Graphics.width }
check "menus still 4:3", $menu_w == 512
check "broken transition build -> no crash, plain fade", Graphics.judge_special_transition(10, "broken") == false
check "broken transition's viewport cleaned up", $broken_vp.disposed?
check "broken transition logged", File.read("DualScreen/widescreen_error.txt").include?("boom")
check "good transition still works", Graphics.judge_special_transition(10, "badupdate") == true
t = Graphics.current_transition
t.update
check "failing transition update -> disposed, no crash", t.disposed? && $bad_vp.disposed?
check "viewports untracked afterwards", WideScreen.tracked_viewports.nil?
puts "ALL OK"
