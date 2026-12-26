# People on the map share one picture per look (six bikers = one trchar013). When that
# picture is thrown away while they still use it, they all turn invisible but keep
# blocking the way. Load it again as soon as that happens.
#
# DualScreen/sprites.txt shows how the people on screen are drawn, written shortly after
# the map is built (after a battle or a door). Repairs are added to sprites_fixed.txt.
module DualScreenSpriteFix
  REPORT_FILE = DualScreenExport::DIR + "/sprites.txt"
  FIXED_FILE  = DualScreenExport::DIR + "/sprites_fixed.txt"
  DELAY = 60           # map updates before the report is written

  @fixed = 0

  module_function

  def guard
    yield
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
    nil
  end

  def lost?(charbitmap)
    return false if !charbitmap.is_a?(AnimatedBitmap)
    bmp = charbitmap.bitmap
    bmp.nil? || bmp.disposed?
  end

  def fixed(name)
    @fixed += 1
    return if @fixed > 50
    File.open(FIXED_FILE, "ab") { |f| f.write("[#{Time.now}] #{name} on map #{$game_map.map_id rescue 0}\n") }
  end

  # does the frame that is shown have any visible pixel?
  def pixels?(bmp, rect)
    (0...rect.height).step(4) do |y|
      (0...rect.width).step(4) { |x| return true if bmp.get_pixel(rect.x + x, rect.y + y).alpha > 0 }
    end
    false
  end

  def report(sprites)
    lines = ["map #{$game_map.map_id} #{Time.now}"]
    sprites.each do |s|
      c = s.character
      next if !c || c.character_name.to_s == "" || !c.should_update?
      if s.disposed?
        lines.push("#{c.id} #{c.character_name} SPRITE DISPOSED")
        next
      end
      bmp = s.bitmap
      gone = bmp.nil? || bmp.disposed?
      r = s.src_rect
      lines.push("#{c.id} #{c.character_name} at #{c.x},#{c.y} bitmap=#{gone ? 'GONE' : "#{bmp.width}x#{bmp.height}"}" +
        " refs=#{(bmp.refcount rescue '?')} pixels=#{gone ? '-' : (pixels?(bmp, r) rescue '?')}" +
        " src=#{r.x},#{r.y},#{r.width},#{r.height} pos=#{s.x},#{s.y},#{s.z} opacity=#{s.opacity} visible=#{s.visible}")
    end
    File.open(REPORT_FILE, "wb") { |f| f.write(lines.join("\n") + "\n") }
  end
end

class Sprite_Character
  alias __dssf_update update unless method_defined?(:__dssf_update)
  def update
    # forget the old name: the game's own update then loads the picture again
    if DualScreenSpriteFix.lost?(@charbitmap)
      DualScreenSpriteFix.guard { DualScreenSpriteFix.fixed(@character_name) }
      @charbitmap = nil
      @character_name = nil
    end
    __dssf_update
  end
end

class Spriteset_Map
  alias __dssf_update update unless method_defined?(:__dssf_update)
  def update(*args)
    ret = __dssf_update(*args)
    if @__dssf_count != :done && @map == $game_map
      @__dssf_count = @__dssf_count.to_i + 1
      if @__dssf_count >= DualScreenSpriteFix::DELAY
        @__dssf_count = :done
        DualScreenSpriteFix.guard { DualScreenSpriteFix.report(@character_sprites) }
      end
    end
    ret
  end
end
