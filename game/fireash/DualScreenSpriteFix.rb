# People on the map share one picture per look (six bikers = one trchar013). On JoiPlay
# that picture can come out empty after a battle: everybody who uses it turns invisible,
# but still blocks the way. It's still loaded, so the game doesn't notice.
#
# So look at the pictures a few times after the map is built (after a battle or a door)
# and load the empty ones again. The player and followers are also checked whenever they
# get another picture (bike, running). It mostly hits 192x192: bikers and the bike. Repairs are logged in DualScreen/sprites_fixed.txt.
module DualScreenSpriteFix
  FIXED_FILE = DualScreenExport::DIR + "/sprites_fixed.txt"
  CHECKS = [1, 10, 40, 80, 160, 320]    # map updates after the map was built
  TRIES  = 5
  SIZE   = 48

  @keep  = []       # empty pictures: never freed, or their memory gets used again
  @blank = {}       # pictures that really are empty
  @lines = 0

  module_function

  def guard
    yield
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
    nil
  end

  # Checks a small copy: get_pixel on the picture itself can give remembered pixels
  # instead of what is really drawn.
  def empty?(bmp)
    @small = Bitmap.new(SIZE, SIZE) if !@small || @small.disposed?
    @small.clear
    @small.stretch_blt(Rect.new(0, 0, SIZE, SIZE), bmp, Rect.new(0, 0, bmp.width, bmp.height))
    (0...SIZE).step(2) do |y|
      (0...SIZE).step(2) { |x| return false if @small.get_pixel(x, y).alpha > 0 }
    end
    true
  end

  def log(text)
    @lines += 1
    return if @lines > 100
    File.open(FIXED_FILE, "ab") { |f| f.write("[#{Time.now}] map #{$game_map.map_id rescue 0}: #{text}\n") }
  end

  # a new copy from the file; the empty ones stay in use meanwhile, so that every try
  # gets other memory
  def load_again(path)
    TRIES.times do |i|
      bmp = BitmapWrapper.new(path)
      return [bmp, i + 1] if !empty?(bmp)
      @keep.push(bmp)
    end
    nil
  end

  def check(sprites, count)
    users = {}
    sprites.each do |s|
      bmp = s.dssf_picture
      (users[bmp.object_id] ||= [bmp, []])[1].push(s) if bmp
    end
    users.each_value do |bmp, list|
      name = list[0].dssf_name
      bmp.dssf_seen = true
      next if @blank[name] || !empty?(bmp)
      path = "Graphics/Characters/" + name
      fresh, tries = load_again(path)
      if !fresh
        @blank[name] = true
        log("#{name} is still empty after #{TRIES} tries (check #{count})")
        next
      end
      bmp.never_dispose = true
      @keep.push(bmp)
      fresh.dssf_seen = true
      fresh.never_dispose = true if list.any? { |s| s.character == $game_player }   # as the game does
      RPG::Cache.setKey(path, fresh)
      list.each { |s| s.dssf_reload }
      fresh.dispose                     # our own reference, the sprites have theirs now
      log("#{name} was empty, loaded again for #{list.length} (check #{count}, try #{tries})")
    end
  end
end

class BitmapWrapper
  attr_accessor :dssf_seen
end

class Sprite_Character
  def dssf_name; @character_name; end

  # the shared picture, or nil for tiles, animated and recoloured ones
  def dssf_picture
    return nil if disposed? || !@charbitmap.is_a?(AnimatedBitmap)
    return nil if @character_name.to_s == "" || @character_name[0, 1] == "[" || @character_hue != 0
    bmp = @charbitmap.bitmap
    bmp.is_a?(BitmapWrapper) && !bmp.disposed? ? bmp : nil
  end

  # takes the new picture from the cache; also when off screen, where update does nothing
  def dssf_reload
    old = @charbitmap
    @charbitmap = AnimatedBitmap.new("Graphics/Characters/" + @character_name, @character_hue)
    old.dispose
    @bushbitmap.dispose if @bushbitmap
    @bushbitmap = nil
    self.bitmap = @charbitmap.bitmap
    update
  end
end

class Spriteset_Map
  alias __dssf_update update unless method_defined?(:__dssf_update)
  def update(*args)
    ret = __dssf_update(*args)
    if @__dssf_count.to_i < DualScreenSpriteFix::CHECKS[-1]
      @__dssf_count = @__dssf_count.to_i + 1
      if DualScreenSpriteFix::CHECKS.include?(@__dssf_count)
        DualScreenSpriteFix.guard { DualScreenSpriteFix.check(@character_sprites, @__dssf_count) }
      end
    end
    ret
  end
end

# player and followers
class Spriteset_Global
  alias __dssf_update update unless method_defined?(:__dssf_update)
  def update(*args)
    ret = __dssf_update(*args)
    @__dssf_count = @__dssf_count.to_i + 1
    DualScreenSpriteFix.guard do
      list = [@playersprite] + (@follower_sprites.instance_variable_get(:@sprites) || [])
      if !DualScreenSpriteFix::CHECKS.include?(@__dssf_count)
        list = list.select { |s| (bmp = s.dssf_picture) && !bmp.dssf_seen }
      end
      DualScreenSpriteFix.check(list, @__dssf_count) if !list.empty?
    end
    ret
  end
end
