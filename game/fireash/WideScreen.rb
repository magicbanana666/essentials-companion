#===============================================================================
# WideScreen (Fire Ash, Essentials v19.1)
# Overworld is rendered at 16:9 (682x384) so you see more of the map instead of
# stretching. Menus (bag, party, summary, PC, shops, title/load screen) switch
# back to 4:3 while the screen is faded to black, so no UI ends up misplaced.
#
# Battles use "pillar mode": the screen stays 16:9, the battle itself is drawn
# exactly as designed (512x384) in the centre, and the sides are filled with a
# blurred, darkened copy of the battle background (like emulator bezels).
#
# Disable without touching scripts: create the file  DualScreen/no_widescreen
#===============================================================================
module WideScreen
  WIDE_W   = 682
  NORMAL_W = Settings::SCREEN_WIDTH    # 512
  HEIGHT   = Settings::SCREEN_HEIGHT   # 384

  @depth   = 0
  @enabled = nil
  @pillar  = false
  @suspend = 0
  @fill    = nil

  module_function

  def enabled?
    @enabled = !(File.exist?(DualScreenExport::DIR + "/no_widescreen") rescue false) if @enabled.nil?
    @enabled
  end

  def log(e)
    Dir.mkdir(DualScreenExport::DIR) rescue nil
    File.open(DualScreenExport::DIR + "/widescreen_error.txt", "ab") { |f| f.write("[#{Time.now}] #{e.class}: #{e.message}\n#{(e.backtrace || [])[0, 5].join("\n")}\n\n") }
  rescue
  end

  # The real screen width (Graphics.width is faked to 512 in pillar mode)
  def real_width
    Graphics.respond_to?(:__ws_width) ? Graphics.__ws_width : Graphics.width
  end

  def offset
    (real_width - NORMAL_W) / 2
  end

  # true while game code should believe the screen is 512 wide and viewports get centred
  def pillar?
    @pillar && @suspend == 0
  end

  # Only Graphics.width reads 512 (no viewport shifting), e.g. to build a
  # transition that hard-codes an 8-column layout
  def narrow_width?
    @narrow_width.to_i > 0
  end

  def with_narrow_width
    @narrow_width = @narrow_width.to_i + 1
    yield
  ensure
    @narrow_width -= 1
  end

  def want_wide?
    enabled? && @depth == 0 && $scene.is_a?(Scene_Map)
  end

  # Switch the internal resolution; keeps the camera on the same spot.
  def apply(w)
    old_w = real_width
    return if old_w == w
    Graphics.resize_screen(w, HEIGHT)
    [:@@viewport0, :@@viewport1, :@@viewport3].each do |cv|
      vp = Spriteset_Map.class_variable_get(cv) rescue nil
      vp.rect.set(0, 0, w, HEIGHT) if vp && !vp.disposed?
    end
    vp2 = Spriteset_Global.class_variable_get(:@@viewport2) rescue nil
    vp2.rect.set(0, 0, w, HEIGHT) if vp2 && !vp2.disposed?
    cx = (w / 2 - Game_Map::TILE_WIDTH / 2) * Game_Map::X_SUBPIXELS
    Game_Player.send(:remove_const, :SCREEN_CENTER_X) if Game_Player.const_defined?(:SCREEN_CENTER_X, false)
    Game_Player.const_set(:SCREEN_CENTER_X, cx)
    if $game_map && $game_map.display_x
      $game_map.display_x -= ((w - old_w) / 2) * Game_Map::X_SUBPIXELS
    end
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log(e)
    @enabled = false
  end

  # CustomTilemap shows its buffer starting at 1/4 of the buffer width, so the
  # buffer must be at least 4/3 of the screen width (+ a margin for scrolling).
  def needed_buffer(w, h)
    [((w * 4) / 3.0).ceil + 96, ((h * 4) / 3.0).ceil + 96]
  end

  def update
    apply(want_wide? ? WIDE_W : NORMAL_W)
  end

  # Run a block at 4:3 (menus; screen is black then). Inside a battle (pillar
  # mode) nothing changes: the battle's own menus are already centred.
  def narrow
    return yield if @pillar
    @depth += 1
    apply(NORMAL_W)
    yield
  ensure
    if !@pillar
      @depth -= 1
      update if @depth == 0
    end
  end

  # Run a block with real Graphics.width / unshifted viewports
  def suspend
    @suspend += 1
    yield
  ensure
    @suspend -= 1
  end

  # Battle wrapper
  def pillar(&block)
    return narrow(&block) if !enabled?
    pillar_on(&block)
  end

  def pillar_on
    @depth += 1
    apply(WIDE_W)
    @pillar = true
    yield
  ensure
    @pillar = false
    dispose_fill
    @depth -= 1
    update if @depth == 0
  end

  # Side fill: the battle background scaled to cover the whole 16:9 screen,
  # blurred and darkened, behind the centred battle.
  def make_fill(src)
    dispose_fill
    return if !src || src.disposed? || offset <= 0
    suspend do
      off = offset
      small_w = [src.width / 8, 1].max
      small_h = [src.height / 8, 1].max
      small = Bitmap.new(small_w, small_h)
      small.stretch_blt(Rect.new(0, 0, small_w, small_h), src, Rect.new(0, 0, src.width, src.height))
      big = Bitmap.new(src.width, src.height)
      big.stretch_blt(Rect.new(0, 0, src.width, src.height), small, Rect.new(0, 0, small_w, small_h))
      small.dispose
      begin
        big.blur; big.blur
      rescue
      end
      zoom = [real_width.to_f / src.width, HEIGHT.to_f / src.height].max
      base_x = (real_width - src.width * zoom) / 2
      base_y = (HEIGHT - src.height * zoom) / 2
      # soft dark gradient towards the battle
      eb = Bitmap.new(off, HEIGHT)
      16.times do |i|
        eb.fill_rect(off - 1 - i, 0, 1, HEIGHT, Color.new(0, 0, 0, 170 - i * 10))
      end
      parts = []
      # Two viewports that only cover the side bars. Same z as the battle
      # (99999) and created after the intro's black overlay, so they are drawn
      # above that overlay without ever covering the battle itself.
      [[0, false], [off + NORMAL_W, true]].each do |vx, right|
        vp = Viewport.new(vx, 0, off, HEIGHT)
        vp.z = 99999
        spr = Sprite.new(vp)
        spr.bitmap = big
        spr.zoom_x = zoom
        spr.zoom_y = zoom
        spr.x = base_x - vx
        spr.y = base_y
        spr.tone = Tone.new(-70, -70, -60, 90)
        edge = Sprite.new(vp)
        edge.bitmap = eb
        edge.mirror = right
        parts.push(vp, spr, edge)
      end
      @fill = [parts, [big, eb]]
    end
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log(e)
  end

  # Screens that open without a fade (Poké Mart): keep the overworld wide, draw
  # the screen centred at 4:3 and dim the map on both sides.
  def centered(&block)
    return yield if !enabled? || @pillar || @depth > 0 || real_width <= NORMAL_W
    pillar_on do
      make_dim
      yield
    end
  end

  def make_dim
    dispose_fill
    off = offset
    return if off <= 0
    suspend do
      parts = []
      [0, off + NORMAL_W].each do |vx|
        vp = Viewport.new(vx, 0, off, HEIGHT)
        vp.z = 99998
        vp.color = Color.new(0, 0, 0, 150)
        parts.push(vp)
      end
      @fill = [parts, []]
    end
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    log(e)
  end

  def dispose_fill
    return if !@fill
    parts, bitmaps = @fill
    parts.reverse.each { |o| o.dispose if o && !o.disposed? }
    bitmaps.each { |b| b.dispose if b && !b.disposed? }
    @fill = nil
  rescue
    @fill = nil
  end
end

#-------------------------------------------------------------------------------
# Pillar mode plumbing: fake Graphics.width, centre new viewports
#-------------------------------------------------------------------------------
module Graphics
  class << self
    alias __ws_width width unless method_defined?(:__ws_width)
    def width
      (WideScreen.pillar? || WideScreen.narrow_width?) ? WideScreen::NORMAL_W : __ws_width
    end
  end
end

# Trainer battle intro "ThreeBallDown" (indoors, daytime) orders its black
# tiles with a fixed 8-entry table per row. At 682 px wide it gets 10 columns
# -> nil -> "TypeError: coerce must return [x, y]". Build it at 512 wide and
# add the missing columns on the right ourselves.
if defined?(Transitions::ThreeBallDown)
  class Transitions::ThreeBallDown
    alias __ws_initialize initialize unless method_defined?(:__ws_initialize)
    def initialize(numframes)
      real_w = Graphics.width
      return __ws_initialize(numframes) if real_w <= WideScreen::NORMAL_W
      WideScreen.with_narrow_width { __ws_initialize(numframes) }
      return if @disposed || !@blacksprites || !@frame
      begin
        tw  = @blackbitmap.width
        th  = @blackbitmap.height
        cx0 = WideScreen::NORMAL_W / tw
        cx  = (real_w + tw - 1) / tw
        cy  = @numtiles / cx0
        for i in 0...cy
          for j in cx0...cx
            s = Sprite.new(@viewport)
            s.x = tw * j
            s.y = th * i
            s.visible = false
            s.bitmap = @blackbitmap
            @blacksprites.push(s)
            @frame.push(@frame[i * cx0 + (j % cx0)])
          end
        end
        @numtiles = @blacksprites.length
        off = (real_w - WideScreen::NORMAL_W) / 2
        @ballsprites.each { |b| b.x += off } if @ballsprites
      rescue Exception => e
        raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
        WideScreen.log(e)
      end
    end
  end
end

class Viewport
  alias __ws_vp_initialize initialize unless method_defined?(:__ws_vp_initialize)
  def initialize(*args)
    if WideScreen.pillar?
      off = WideScreen.offset
      if args.length >= 4
        args = args.dup
        args[0] = args[0] + off
      elsif args[0].is_a?(Rect)
        r = args[0]
        args = [Rect.new(r.x + off, r.y, r.width, r.height)]
      elsif args.empty?
        args = [off, 0, WideScreen::NORMAL_W, WideScreen::HEIGHT]
      end
    end
    __ws_vp_initialize(*args)
    WideScreen.tracked_viewports.push(self) if WideScreen.tracked_viewports
  end
end

#-------------------------------------------------------------------------------
# Safety net for animated screen transitions (battle intros etc.): if one fails
# to build or to animate, log it and fall back to a plain fade instead of
# crashing the game. (The game itself already does this for image transitions.)
#-------------------------------------------------------------------------------
module WideScreen
  class << self
    attr_reader :tracked_viewports

    # Collects the viewports created inside the block, so a transition that
    # failed halfway can be cleaned off the screen.
    def track_viewports
      outer = @tracked_viewports
      @tracked_viewports = []
      yield
    ensure
      made = @tracked_viewports || []
      @tracked_viewports = outer
      outer.concat(made) if outer
    end

    def fatal?(e)
      e.is_a?(SystemExit) || e.class.name == "Reset"
    end
  end
end

if Graphics.respond_to?(:judge_special_transition)
  module Graphics
    class << self
      alias __ws_judge_special_transition judge_special_transition unless method_defined?(:__ws_judge_special_transition)
      def judge_special_transition(*args)
        made = nil
        begin
          WideScreen.track_viewports do
            begin
              __ws_judge_special_transition(*args)
            ensure
              made = WideScreen.tracked_viewports.dup
            end
          end
        rescue Exception => e
          raise e if WideScreen.fatal?(e)
          WideScreen.log(e)
          (made || []).each { |vp| vp.dispose rescue nil }
          t = Graphics.class_variable_get(:@@transition) rescue nil
          (t.dispose rescue nil) if t
          Graphics.class_variable_set(:@@transition, nil) rescue nil
          false   # -> game falls back to a normal (fade) transition
        end
      end
    end
  end
end

if defined?(Transitions)
  Transitions.constants.each do |c|
    k = Transitions.const_get(c)
    next unless k.is_a?(Class) && k.method_defined?(:update) && !k.method_defined?(:__ws_tr_update)
    k.class_eval do
      alias_method :__ws_tr_update, :update
      def update
        __ws_tr_update
      rescue Exception => e
        raise e if WideScreen.fatal?(e)
        WideScreen.log(e)
        (dispose rescue nil)
        @disposed = true
        (@viewport.dispose rescue nil) if @viewport && !(@viewport.disposed? rescue true)
      end
    end
  end
end

#-------------------------------------------------------------------------------
# Menus / sub-screens: everything opened through a fade runs at 4:3
#-------------------------------------------------------------------------------
alias __ws_pbFadeOutIn pbFadeOutIn unless defined?(__ws_pbFadeOutIn)
def pbFadeOutIn(*args, &block)
  __ws_pbFadeOutIn(*args) { WideScreen.narrow { block.call if block } }
end

alias __ws_pbFadeOutInWithUpdate pbFadeOutInWithUpdate unless defined?(__ws_pbFadeOutInWithUpdate)
def pbFadeOutInWithUpdate(*args, &block)
  __ws_pbFadeOutInWithUpdate(*args) { WideScreen.narrow { block.call if block } }
end

# Battles: the intro transition plays wide, the battle itself in pillar mode
alias __ws_pbBattleAnimation pbBattleAnimation unless defined?(__ws_pbBattleAnimation)
def pbBattleAnimation(*args, &block)
  __ws_pbBattleAnimation(*args) { WideScreen.pillar { block.call if block } }
end

# The map spritesets are rebuilt at the end of a battle: do that with the real
# screen size, not the faked battle one.
alias __ws_pbSceneStandby pbSceneStandby unless defined?(__ws_pbSceneStandby)
def pbSceneStandby
  $scene.disposeSpritesets if $scene && $scene.is_a?(Scene_Map)
  RPG::Cache.clear
  Graphics.frame_reset
  yield
  WideScreen.suspend { $scene.createSpritesets if $scene && $scene.is_a?(Scene_Map) }
end

class PokeBattle_Scene
  alias __ws_pbCreateBackdropSprites pbCreateBackdropSprites unless method_defined?(:__ws_pbCreateBackdropSprites)
  def pbCreateBackdropSprites
    __ws_pbCreateBackdropSprites
    bg = @sprites["battle_bg"]
    WideScreen.make_fill(bg.bitmap) if bg && bg.bitmap && WideScreen.pillar?
  end
end

# Poké Mart: Buy/Sell open without a fade and lay out against Graphics.width,
# so at 682 wide the item list and text box ended up off the shop background.
if defined?(PokemonMartScreen)
  class PokemonMartScreen
    alias __ws_pbBuyScreen pbBuyScreen unless method_defined?(:__ws_pbBuyScreen)
    def pbBuyScreen(*args)
      WideScreen.centered { __ws_pbBuyScreen(*args) }
    end

    alias __ws_pbSellScreen pbSellScreen unless method_defined?(:__ws_pbSellScreen)
    def pbSellScreen(*args)
      WideScreen.centered { __ws_pbSellScreen(*args) }
    end
  end
end

# While a centred screen is open the overworld behind it is still drawn and
# updated: it must keep using the real (wide) screen size, not the faked 512.
alias __ws_pbUpdateSceneMap pbUpdateSceneMap unless defined?(__ws_pbUpdateSceneMap)
def pbUpdateSceneMap(*args)
  WideScreen.suspend { __ws_pbUpdateSceneMap(*args) }
end

alias __ws_pbScrollMap pbScrollMap unless defined?(__ws_pbScrollMap)
def pbScrollMap(*args)
  WideScreen.suspend { __ws_pbScrollMap(*args) }
end

class Spriteset_Map
  alias __ws_ssm_update update unless method_defined?(:__ws_ssm_update)
  def update(*args)
    WideScreen.suspend { __ws_ssm_update(*args) }
  end
end

#-------------------------------------------------------------------------------
# Room mask: Fire Ash packs many identical interiors (marts, centres, houses)
# side by side on one big map, separated by 8 columns of a black filler tile.
# At 4:3 you never see the neighbouring room; at 16:9 you would. The room the
# player is in is found by a flood fill over non-filler tiles, and everything
# left/right of it is covered with black (only while the screen is wide).
#-------------------------------------------------------------------------------
module WideScreen
  module RoomMask
    @map_id = nil
    @filler = nil
    @box    = nil   # [x0, y0, x1, y1] in tiles (inclusive)
    @sprites = nil

    module_function

    # The most common plain tile (layer 0 only) if it covers a big part of the
    # map and is (nearly) black in the tileset image; nil otherwise.
    def find_filler(d)
      return nil if outdoor_map?
      xs, ys = d.xsize, d.ysize
      counts = Hash.new(0)
      ys.times do |y|
        xs.times do |x|
          id = d[x, y, 0]
          next if !id || id < 384 || (d[x, y, 1] || 0) != 0 || (d.zsize > 2 && (d[x, y, 2] || 0) != 0)
          counts[id] += 1
        end
      end
      id, n = counts.max_by { |_k, v| v }
      return nil if !id || n < xs * ys / 4
      bmp = RPG::Cache.tileset($game_map.tileset_name) rescue nil
      return nil if !bmp
      i = id - 384
      sx = (i % 8) * 32
      sy = (i / 8) * 32
      readable = false
      [4, 15, 27].each do |ox|
        [4, 15, 27].each do |oy|
          c = bmp.get_pixel(sx + ox, sy + oy) rescue nil
          next if !c || c.alpha == 0
          readable = true
          return nil if c.red + c.green + c.blue > 45
        end
      end
      # JoiPlay can't read pixels of very tall tilesets (get_pixel comes back
      # transparent, e.g. the green grass of Viridian City). Then only accept
      # the tile if it really splits the map like the packed interiors do:
      # it fills a whole column somewhere.
      return nil if !readable && !full_column?(d, id)
      id
    end

    def outdoor_map?
      md = (GameData::MapMetadata.try_get($game_map.map_id) rescue nil)
      return md.outdoor_map ? true : false if md && md.respond_to?(:outdoor_map)
      (pbGetMetadata($game_map.map_id, MetadataOutdoor) ? true : false) rescue false
    end

    def full_column?(d, id)
      (1...(d.xsize - 1)).any? do |x|
        (0...d.ysize).all? do |y|
          a = d[x, y, 0] || 0
          (a == 0 || a == id) && (d[x, y, 1] || 0) == 0 && (d.zsize < 3 || (d[x, y, 2] || 0) == 0)
        end
      end
    end

    def void?(d, x, y)
      a = d[x, y, 0] || 0
      b = d[x, y, 1] || 0
      c = d.zsize > 2 ? (d[x, y, 2] || 0) : 0
      return true if a == 0 && b == 0 && c == 0
      a == @filler && b == 0 && c == 0
    end

    def find_room(d, px, py)
      return nil if !@filler || px < 0 || py < 0 || px >= d.xsize || py >= d.ysize
      return nil if void?(d, px, py)
      xs, ys = d.xsize, d.ysize
      seen = {}
      stack = [[px, py]]
      seen[py * xs + px] = true
      x0 = x1 = px; y0 = y1 = py
      while (cur = stack.pop)
        x, y = cur
        x0 = x if x < x0; x1 = x if x > x1; y0 = y if y < y0; y1 = y if y > y1
        [[x + 1, y], [x - 1, y], [x, y + 1], [x, y - 1]].each do |nx, ny|
          next if nx < 0 || ny < 0 || nx >= xs || ny >= ys
          k = ny * xs + nx
          next if seen[k] || void?(d, nx, ny)
          seen[k] = true
          stack.push([nx, ny])
        end
      end
      return nil if x0 == 0 && x1 == xs - 1   # spans the whole map: nothing to hide
      return nil if x1 - x0 < 4 || y1 - y0 < 3 # no real room is this small (path, bridge)
      [x0, y0, x1, y1]
    end

    def update
      if !WideScreen.enabled? || WideScreen.real_width <= WideScreen::NORMAL_W || !$game_map || !$game_player
        hide
        return
      end
      d = $game_map.data
      if @map_id != $game_map.map_id
        @map_id = $game_map.map_id
        @filler = find_filler(d)
        @box = nil
        @box_at = nil
      end
      if !@filler
        hide
        return
      end
      px, py = $game_player.x, $game_player.y
      inside = @box && px >= @box[0] && px <= @box[2] && py >= @box[1] && py <= @box[3]
      if !inside && @box_at != [px, py]
        @box_at = [px, py]
        @box = find_room(d, px, py) || false
      end
      return hide if !@box
      draw
    rescue Exception => e
      raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
      WideScreen.log(e)
      @filler = nil
      hide
    end

    def viewport
      Spriteset_Map.class_variable_get(:@@viewport1) rescue nil
    end

    def draw
      vp = viewport
      return hide if !vp || vp.disposed?
      if !@sprites || @sprites.any? { |s| s.disposed? } || @sprites[0].viewport != vp
        dispose
        bmp = Bitmap.new(16, 16)
        bmp.fill_rect(0, 0, 16, 16, Color.new(0, 0, 0))
        @sprites = 2.times.map do
          s = Sprite.new(vp)
          s.bitmap = bmp
          s.z = 99_000
          s
        end
      end
      w = WideScreen.real_width
      h = WideScreen::HEIGHT
      tw = Game_Map::TILE_WIDTH
      left  = @box[0] * tw - ($game_map.display_x / Game_Map::X_SUBPIXELS.to_f).round
      right = (@box[2] + 1) * tw - ($game_map.display_x / Game_Map::X_SUBPIXELS.to_f).round
      l, r = @sprites
      l.visible = left > 0
      l.x = 0; l.y = 0
      l.zoom_x = [left, 1].max / 16.0; l.zoom_y = h / 16.0
      r.visible = right < w
      r.x = right; r.y = 0
      r.zoom_x = [w - right, 1].max / 16.0; r.zoom_y = h / 16.0
    end

    def hide
      @sprites.each { |s| s.visible = false if !s.disposed? } if @sprites
    end

    def dispose
      return if !@sprites
      bmp = @sprites[0].bitmap rescue nil
      @sprites.each { |s| s.dispose if !s.disposed? }
      bmp.dispose if bmp && !bmp.disposed?
      @sprites = nil
    end
  end
end

class Spriteset_Map
  alias __ws_mask_update update unless method_defined?(:__ws_mask_update)
  def update(*args)
    ret = __ws_mask_update(*args)
    WideScreen::RoomMask.update
    ret
  end
end

#-------------------------------------------------------------------------------
# Overworld
#-------------------------------------------------------------------------------
class Scene_Map
  alias __ws_update update unless method_defined?(:__ws_update)
  def update
    WideScreen.update if !WideScreen.pillar?
    __ws_update
  end
end

# Give every tilemap a drawing buffer big enough for the wide screen from the
# start (before anything is drawn into it).
class CustomTilemap
  alias __ws_initialize initialize unless method_defined?(:__ws_initialize)
  def initialize(*args)
    __ws_initialize(*args)
    begin
      nw, nh = WideScreen.needed_buffer(WideScreen::WIDE_W, WideScreen::HEIGHT)
      if @layer0 && @layer0.bitmap && (@layer0.bitmap.width < nw || @layer0.bitmap.height < nh)
        bw = [nw, @layer0.bitmap.width].max
        bh = [nh, @layer0.bitmap.height].max
        @layer0.bitmap.dispose
        @layer0.bitmap = Bitmap.new(bw, bh)
        @backbuffer.dispose if @backbuffer && !@backbuffer.disposed?
        @backbuffer = Bitmap.new(bw, bh)
      end
    rescue Exception => e
      raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
      WideScreen.log(e)
    end
  end
end

# Title / load screen are 4:3
class Scene_Intro
  alias __ws_main main unless method_defined?(:__ws_main)
  def main
    WideScreen.apply(WideScreen::NORMAL_W)
    __ws_main
  end
end

# Event pictures were placed for a 512 wide screen: centre them.
class Sprite_Picture
  alias __ws_update update unless method_defined?(:__ws_update)
  def update
    __ws_update
    @sprite.x += WideScreen.offset if @sprite && !@sprite.disposed? && WideScreen.offset != 0 && !WideScreen.pillar?
  end
end
