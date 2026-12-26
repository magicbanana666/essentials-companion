# 16:9 for Fire Ash (Essentials v19.1). The overworld runs at 682x384 so you see more of
# the map, nothing is stretched. Menus go back to 4:3 while the screen is black.
#
# Battles stay at 512x384 in the middle ("pillar mode"), with a blurred copy of the
# background on the sides.
#
# To turn it off, create an empty file DualScreen/no_widescreen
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

  # real width, Graphics.width says 512 in pillar mode
  def real_width
    Graphics.respond_to?(:__ws_width) ? Graphics.__ws_width : Graphics.width
  end

  def offset
    (real_width - NORMAL_W) / 2
  end

  # true = the game thinks the screen is 512 wide and viewports get centred
  def pillar?
    @pillar && @suspend == 0
  end

  # only fakes Graphics.width, for transitions with a fixed 8 columns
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

  # changes the resolution, the camera stays where it was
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

  # CustomTilemap starts showing its buffer at 1/4 of the width, so it has to be at
  # least 4/3 of the screen, plus some room for scrolling
  def needed_buffer(w, h)
    [((w * 4) / 3.0).ceil + 96, ((h * 4) / 3.0).ceil + 96]
  end

  def update
    apply(want_wide? ? WIDE_W : NORMAL_W)
  end

  # runs a block at 4:3, the screen is black then. Does nothing in a battle, its menus
  # are centred already.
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

  # runs a block with the real width
  def suspend
    @suspend += 1
    yield
  ensure
    @suspend -= 1
  end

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

  # sides of the screen: the battle background, blurred and darkened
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
      eb = Bitmap.new(off, HEIGHT)
      16.times do |i|
        eb.fill_rect(off - 1 - i, 0, 1, HEIGHT, Color.new(0, 0, 0, 170 - i * 10))
      end
      parts = []
      # Two viewports for just the side bars. Same z as the battle (99999) but made after
      # the intro's black overlay, so they end up above it.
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

  # for screens that open without a fade (Poké Mart): map stays wide and gets dimmed,
  # the shop sits in the middle at 4:3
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

# fake Graphics.width and centre new viewports
module Graphics
  class << self
    alias __ws_width width unless method_defined?(:__ws_width)
    def width
      (WideScreen.pillar? || WideScreen.narrow_width?) ? WideScreen::NORMAL_W : __ws_width
    end
  end
end

# The pictures of the battle intros and of the Fly animation are made for a screen 512
# wide, so at 682 the right side stayed uncovered. While one of those plays, the picture
# cache hands out copies that fit the real width.
module WideScreen
  STRETCH = /\A(?:black_half|black_curve|black_wedge_\d|water_\d|vsFlash)\z/i

  class << self
    def wide_pictures(kind)
      old_kind, old_made = @pic_kind, @pic_made
      @pic_kind, @pic_made = kind, []
      yield
    ensure
      free_wide_pictures
      @pic_kind, @pic_made = old_kind, old_made
    end

    # also called when the intro is over and the battle starts
    def free_wide_pictures
      (@pic_made || []).each { |b| b.dispose if !b.disposed? }
      @pic_made = []
      @pic_kind = nil
    rescue Exception => e
      raise e if fatal?(e)
      log(e)
    end

    def widen(kind, filename, src)
      return src if @pic_kind != kind || !src || pillar? || narrow_width? || real_width <= NORMAL_W
      name = File.basename(filename.to_s, ".*")
      ret = kind == :fly ? widen_fly(name, src) : widen_intro(name, src)
      return src if !ret
      @pic_made.push(ret)
      src.dispose     # gives back the reference the cache counted for us
      ret
    rescue Exception => e
      raise e if fatal?(e)
      log(e)
      src
    end

    def widen_intro(name, src)
      w, h = src.width, src.height
      case name
      when STRETCH
        stretched(src, (w * real_width / NORMAL_W.to_f).ceil)
      when /\Ablack_square\z/i
        cols = (real_width / w.to_f).ceil     # 11 columns of 62 instead of 10.7 of 64
        stretched(src, (real_width / cols.to_f).ceil)
      when /\AvsBar_/i                        # a repeating pattern
        b = Bitmap.new(w * 2, h)
        2.times { |i| b.blt(i * w, 0, src, Rect.new(0, 0, w, h)) }
        b
      when /\AvsTrainer_/i                    # in the middle of its half
        half = real_width / 2
        return nil if w >= half
        b = Bitmap.new(half, h)
        b.blt((half - w) / 2, 0, src, Rect.new(0, 0, w, h))
        b
      end
    end

    # the ball stays round in the middle, only the stripes get longer
    def widen_fly(name, src)
      return nil if name !~ /\AhiddenMovebg\z/i
      w, h = src.width, src.height
      side = (real_width - w + 1) / 2
      return nil if side <= 0
      b = Bitmap.new(real_width, h)
      b.stretch_blt(Rect.new(0, 0, side, h), src, Rect.new(0, 0, 16, h))
      b.stretch_blt(Rect.new(real_width - side, 0, side, h), src, Rect.new(w - 16, 0, 16, h))
      b.blt((real_width - w) / 2, 0, src, Rect.new(0, 0, w, h))
      b
    end

    def stretched(src, w)
      b = Bitmap.new(w, src.height)
      b.stretch_blt(Rect.new(0, 0, w, src.height), src, Rect.new(0, 0, src.width, src.height))
      b
    end

    # For a map change inside a fade (Fly, Dig, Dive...): build the new map at the full
    # width. At 512 its rain, snow and darkness only covered the left part.
    def full_width
      return yield if !enabled? || @pillar || @depth == 0
      depth = @depth
      begin
        @depth = 0
        apply(WIDE_W)
        yield
      ensure
        @depth = depth
      end
    end
  end
end

module RPG
  module Cache
    class << self
      if method_defined?(:transition)
        alias __ws_transition transition unless method_defined?(:__ws_transition)
        def transition(filename, *args)
          WideScreen.widen(:intro, filename, __ws_transition(filename, *args))
        end
      end
      if method_defined?(:picture)
        alias __ws_picture picture unless method_defined?(:__ws_picture)
        def picture(filename, *args)
          WideScreen.widen(:fly, filename, __ws_picture(filename, *args))
        end
      end
    end
  end
end

# These two time their squares for 48 of them. With more squares the last ones came too
# late and the screen never got completely black.
if defined?(Transitions)
  [:SnakeSquares, :DiagonalBubble].each do |c|
    next if !Transitions.const_defined?(c)
    Transitions.const_get(c).class_eval do
      alias_method :__ws_initialize, :initialize unless private_method_defined?(:__ws_initialize)
      def initialize(numframes, *args)
        __ws_initialize(numframes, *args)
        return if @disposed || !@frame || Graphics.width <= WideScreen::NORMAL_W
        last = @frame.compact.max.to_f
        want = numframes * (is_a?(Transitions::SnakeSquares) ? 0.77 : 0.68)   # as at 512
        @frame.map! { |f| f * want / last } if last > want
      end
    end
  end
end

if defined?(pbHiddenMoveAnimation)
  alias __ws_pbHiddenMoveAnimation pbHiddenMoveAnimation unless defined?(__ws_pbHiddenMoveAnimation)
  def pbHiddenMoveAnimation(*args)
    WideScreen.wide_pictures(:fly) { __ws_pbHiddenMoveAnimation(*args) }
  end
end

class Scene_Map
  if method_defined?(:transfer_player)
    alias __ws_transfer_player transfer_player unless method_defined?(:__ws_transfer_player)
    def transfer_player(*args)
      WideScreen.full_width { __ws_transfer_player(*args) }
    end
  end
end

# The ThreeBallDown intro (indoors, daytime) has a fixed table of 8 columns. At 682
# wide it needs 10, gets nil and crashes with "coerce must return [x, y]". So build it
# at 512 and add the missing columns here.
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

# If a battle intro breaks, log it and use a normal fade instead of crashing. The game
# already does this for image transitions.
module WideScreen
  class << self
    attr_reader :tracked_viewports

    # remember the viewports made in here, so a half finished transition can be cleaned up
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

# everything that opens through a fade runs at 4:3
alias __ws_pbFadeOutIn pbFadeOutIn unless defined?(__ws_pbFadeOutIn)
def pbFadeOutIn(*args, &block)
  __ws_pbFadeOutIn(*args) { WideScreen.narrow { block.call if block } }
end

alias __ws_pbFadeOutInWithUpdate pbFadeOutInWithUpdate unless defined?(__ws_pbFadeOutInWithUpdate)
def pbFadeOutInWithUpdate(*args, &block)
  __ws_pbFadeOutInWithUpdate(*args) { WideScreen.narrow { block.call if block } }
end

# the intro plays wide, the battle itself in pillar mode
alias __ws_pbBattleAnimation pbBattleAnimation unless defined?(__ws_pbBattleAnimation)
def pbBattleAnimation(*args, &block)
  WideScreen.wide_pictures(:intro) do
    __ws_pbBattleAnimation(*args) do
      WideScreen.free_wide_pictures
      WideScreen.pillar { block.call if block }
    end
  end
end

# the map is rebuilt when a battle ends, that needs the real width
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

# Buy and Sell use Graphics.width and open without a fade, so at 682 the list and text
# box were next to the shop background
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

# the map behind a centred screen still gets drawn, with the real width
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

# Fire Ash puts lots of identical rooms (marts, centres, houses) next to each other on
# one big map with 8 black columns in between. In 16:9 you'd see the neighbours. So look
# for the room the player is in with a flood fill and cover the rest in black.
module WideScreen
  module RoomMask
    @map_id = nil
    @filler = nil
    @box    = nil   # [x0, y0, x1, y1] in tiles (inclusive)
    @sprites = nil

    module_function

    # the most common tile (layer 0 only), if there's enough of it and it's almost black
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
      # JoiPlay can't read very tall tilesets, every pixel comes back transparent (the grass
      # in Viridian City did that). Then the tile only counts if it fills a whole column
      # somewhere, like between the packed rooms.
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

class Scene_Map
  alias __ws_update update unless method_defined?(:__ws_update)
  def update
    WideScreen.update if !WideScreen.pillar?
    __ws_update
  end
end

# tilemaps need a big enough buffer from the start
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

# title and load screen are 4:3
class Scene_Intro
  alias __ws_main main unless method_defined?(:__ws_main)
  def main
    WideScreen.apply(WideScreen::NORMAL_W)
    __ws_main
  end
end

# event pictures were placed for 512, so centre them
class Sprite_Picture
  alias __ws_update update unless method_defined?(:__ws_update)
  def update
    __ws_update
    @sprite.x += WideScreen.offset if @sprite && !@sprite.disposed? && WideScreen.offset != 0 && !WideScreen.pillar?
  end
end
