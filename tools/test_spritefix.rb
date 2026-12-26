# Tests DualScreenSpriteFix.rb with the game's reference counting for shared pictures.
# java -jar jruby.jar tools/test_spritefix.rb
require "tmpdir"
SRC = File.expand_path("../game/fireash/DualScreenSpriteFix.rb", __dir__)
Dir.chdir(Dir.mktmpdir)
Dir.mkdir("DualScreen")
def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

module DualScreenExport; DIR = "DualScreen"; def self.log_error(e); raise e; end; end
R = Struct.new(:x, :y, :width, :height)
class Bmp
  attr_reader :refcount
  def initialize; @refcount = 1; end
  def add; @refcount += 1; end
  def dispose; @refcount -= 1; end
  def disposed?; @refcount <= 0; end
  def width; 192; end
  def height; 192; end
  def get_pixel(*_a); Struct.new(:alpha).new(255); end
end
$cache = nil; $loads = 0
class AnimatedBitmap
  def initialize
    if $cache && !$cache.disposed? then $cache.add else $cache = Bmp.new; $loads += 1 end
    @b = $cache
  end
  def bitmap; @b; end
end
Ev = Struct.new(:id, :character_name, :x, :y) { def should_update?; true; end }
class Sprite_Character
  attr_reader :character, :bitmap
  def initialize(c); @character = c; update; end
  def update
    if @character_name != @character.character_name
      @character_name = @character.character_name
      @charbitmap = AnimatedBitmap.new
    end
    @bitmap = @charbitmap.bitmap
  end
  def disposed?; false; end
  def src_rect; R.new(0, 0, 48, 48); end
  def x; 0; end
  def y; 0; end
  def z; 0; end
  def opacity; 255; end
  def visible; true; end
end
class Spriteset_Map
  attr_reader :character_sprites
  def initialize(m); @map = m; @character_sprites = (1..6).map { |i| Sprite_Character.new(Ev.new(i, "trchar013", i, 1)) }; end
  def update; @character_sprites.each { |s| s.update }; end
end
$game_map = Struct.new(:map_id).new(166)
load SRC

set = Spriteset_Map.new($game_map)
set.update
check "one shared picture, no repair needed", $loads == 1 && !File.exist?("DualScreen/sprites_fixed.txt")
$cache.dispose until $cache.disposed?
set.update
check "everybody has a picture again", set.character_sprites.none? { |s| s.bitmap.disposed? }
check "loaded once and shared by all six", $loads == 2 && $cache.refcount == 6
check "repairs are logged", File.readlines("DualScreen/sprites_fixed.txt").length == 6
60.times { set.update }
rep = File.read("DualScreen/sprites.txt")
check "report lists the six", rep.lines.length == 7 && rep.include?("bitmap=192x192 refs=6 pixels=true")
puts "ALL OK"
