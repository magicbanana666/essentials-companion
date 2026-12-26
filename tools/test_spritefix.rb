# Tests DualScreenSpriteFix.rb with shared, reference counted pictures that turn empty.
# java -jar jruby.jar tools/test_spritefix.rb
require "tmpdir"
SRC = File.expand_path("../game/fireash/DualScreenSpriteFix.rb", __dir__)
Dir.chdir(Dir.mktmpdir)
Dir.mkdir("DualScreen")
def check(name, cond); raise "FAIL: #{name}" unless cond; puts "ok  #{name}"; end

module DualScreenExport; DIR = "DualScreen"; def self.log_error(e); raise e; end; end
Rect = Struct.new(:x, :y, :width, :height)
class Bitmap
  attr_accessor :full
  def initialize(*_a); @full = false; end
  def clear; @full = false; end
  def stretch_blt(_d, src, _s); raise "disposed" if src.disposed?; @full = src.full; end
  def get_pixel(*_a); Struct.new(:alpha).new(@full ? 255 : 0); end
  def disposed?; @gone; end
  def dispose; @gone = true; end
  def width; 192; end
  def height; 192; end
end
$bad_loads = 0; $loads = 0
class BitmapWrapper < Bitmap
  attr_accessor :never_dispose
  attr_reader :refcount
  def initialize(path)
    super
    $loads += 1; @refcount = 1
    @full = $bad_loads <= 0 && path !~ /nothing/
    $bad_loads -= 1
  end
  def addRef; @refcount += 1; end
  def dispose; return if disposed?; @refcount -= 1; super if @refcount <= 0 && !never_dispose; end
end
module RPG; module Cache
  @cache = {}
  def self.setKey(k, o); @cache[k] = o; end
  def self.at(k); @cache[k]; end
  def self.load(k)
    c = @cache[k]
    if c && !c.disposed? then c.addRef; c else @cache[k] = BitmapWrapper.new(k) end
  end
end; end
class AnimatedBitmap
  attr_reader :bitmap
  def initialize(p, _h); @bitmap = RPG::Cache.load(p); end
  def dispose; @bitmap.dispose; end
end
class Sprite_Character
  attr_accessor :bitmap
  def initialize(n); @character_name = n; @character_hue = 0; @charbitmap = AnimatedBitmap.new("Graphics/Characters/" + n, 0); update; end
  def update; @bitmap = @charbitmap.bitmap; end
  def disposed?; false; end
end
class Spriteset_Map
  attr_reader :character_sprites
  def initialize(names); @character_sprites = names.map { |n| Sprite_Character.new(n) }; end
  def update; @character_sprites.each { |s| s.update }; end
end
$game_map = Struct.new(:map_id).new(166)
load SRC
KEY = "Graphics/Characters/trchar013"
LOG = "DualScreen/sprites_fixed.txt"
all_ok = lambda { |s| s.character_sprites.all? { |c| c.bitmap.full && !c.bitmap.disposed? } }

set = Spriteset_Map.new(["trchar013"] * 6 + ["", "trchar001"])
set.character_sprites.delete_at(6)
400.times { set.update }
check "good pictures are left alone", $loads == 3 && !File.exist?(LOG)

$loads = 0; RPG::Cache.setKey(KEY, nil); $bad_loads = 1
set = Spriteset_Map.new(["trchar013"] * 6)
old = RPG::Cache.at(KEY)
set.update
check "empty after loading -> repaired at once", all_ok.(set) && $loads == 2
check "one new picture shared by six", RPG::Cache.at(KEY).refcount == 6
check "the empty one is kept, not freed", !old.disposed?
RPG::Cache.at(KEY).full = false; $bad_loads = 2
9.times { set.update }
check "emptied later, two bad tries -> repaired", all_ok.(set) && File.read(LOG).include?("try 3")
now = RPG::Cache.at(KEY)
set.character_sprites.each { |s| s.instance_variable_get(:@charbitmap).dispose }
check "freed normally afterwards", now.disposed?
$loads = 0
set = Spriteset_Map.new(["nothing"]); 400.times { set.update }
check "really empty picture: tried once, then left alone", $loads == 6
puts "ALL OK"
