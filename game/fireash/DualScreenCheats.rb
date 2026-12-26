# Cheats and the PokeEditor. The app writes DualScreen/cmd.json, we run it on the
# overworld and answer in cmd_result.json. Also writes editor.json (the lists for the
# editor) and perf.json (fps).
module DualScreenCheats
  CMD_FILE    = DualScreenExport::DIR + "/cmd.json"
  RESULT_FILE = DualScreenExport::DIR + "/cmd_result.json"
  EDITOR_FILE = DualScreenExport::DIR + "/editor.json"
  PERF_FILE   = DualScreenExport::DIR + "/perf.json"
  STATS = [:HP, :ATTACK, :DEFENSE, :SPECIAL_ATTACK, :SPECIAL_DEFENSE, :SPEED]

  @frame = 0
  @force_species = nil   # "next wild Pokémon" cheat (session only, not saved)
  @force_shiny = false
  @editor_done = false

  def self.force_species; @force_species; end
  def self.force_shiny; @force_shiny; end
  @fps_frames = 0
  @fps_t = nil

  module_function

  # small JSON parser, mkxp has none
  def parse_json(str)
    @s = str; @i = 0
    v = j_value
    v
  end

  def j_ws; @i += 1 while @i < @s.length && " \t\r\n".include?(@s[@i]); end

  def j_value
    j_ws
    c = @s[@i]
    case c
    when "{"
      @i += 1; h = {}; j_ws
      if @s[@i] == "}" then @i += 1; return h; end
      loop do
        j_ws; k = j_string; j_ws; @i += 1   # :
        h[k] = j_value; j_ws
        if @s[@i] == "," then @i += 1 else @i += 1; break end
      end
      h
    when "["
      @i += 1; a = []; j_ws
      if @s[@i] == "]" then @i += 1; return a; end
      loop do
        a.push(j_value); j_ws
        if @s[@i] == "," then @i += 1 else @i += 1; break end
      end
      a
    when "\"" then j_string
    when "t" then @i += 4; true
    when "f" then @i += 5; false
    when "n" then @i += 4; nil
    else
      st = @i
      @i += 1 while @i < @s.length && "+-0123456789.eE".include?(@s[@i])
      num = @s[st...@i]
      num.include?(".") || num.include?("e") ? num.to_f : num.to_i
    end
  end

  def j_string
    @i += 1   # opening quote
    out = +""
    while @i < @s.length
      c = @s[@i]
      if c == "\""
        @i += 1; break
      elsif c == "\\"
        n = @s[@i + 1]
        case n
        when "n" then out << "\n"
        when "t" then out << "\t"
        when "r" then out << "\r"
        when "u" then out << [@s[@i + 2, 4].to_i(16)].pack("U"); @i += 4
        else out << n
        end
        @i += 2
      else
        out << c; @i += 1
      end
    end
    out
  end

  # lists for the editor, once per session
  def export_editor
    species = []
    GameData::Species.each do |sp|
      species.push({
        "id" => sp.id.to_s, "base" => sp.species.to_s, "form" => sp.form, "name" => sp.name,
        "fname" => (sp.form_name rescue nil), "num" => (sp.id_number rescue 0),
        "types" => [sp.type1, sp.type2].compact.uniq.map(&:to_s),
        "icon" => (GameData::Species.icon_filename(sp.species, sp.form) rescue nil)
      })
    end
    moves = []
    GameData::Move.each do |m|
      moves.push({ "id" => m.id.to_s, "name" => m.name, "type" => m.type.to_s,
                   "cat" => DualScreenExport::CATEGORIES[m.category] || "", "power" => m.base_damage,
                   "acc" => m.accuracy, "pp" => m.total_pp })
    end
    items = []
    GameData::Item.each do |it|
      items.push({ "id" => it.id.to_s, "name" => it.name, "pocket" => it.pocket,
                   "icon" => (GameData::Item.icon_filename(it.id) rescue nil) }.merge(item_use_info(it)))
    end
    natures = []
    GameData::Nature.each do |n|
      ch = (n.stat_changes rescue []) || []
      up = ch.find { |c| c[1] > 0 }; dn = ch.find { |c| c[1] < 0 }
      natures.push({ "id" => n.id.to_s, "name" => n.name, "up" => (up ? up[0].to_s : nil), "down" => (dn ? dn[0].to_s : nil) })
    end
    DualScreenExport.write_file(EDITOR_FILE, DualScreenExport.json({
      "species" => species, "moves" => moves, "items" => items, "natures" => natures,
      "pockets" => (PokemonBag.pocketNames rescue []), "generated" => Time.now.to_i
    }))
    @editor_done = true
  end

  # extra fields for the editor, end up in party_info
  def editor_fields(pkmn)
    abil = (pkmn.getAbilityList rescue []).map do |a|
      { "id" => a[0].to_s, "name" => (GameData::Ability.get(a[0]).name rescue a[0].to_s), "index" => a[1] }
    end
    learn = []
    begin
      sp = pkmn.species_data
      (sp.moves || []).each { |m| learn.push(m[1].to_s) }
      (sp.tutor_moves || []).each { |m| learn.push(m.to_s) }
      (sp.egg_moves || []).each { |m| learn.push(m.to_s) }
    rescue
    end
    {
      "sid"       => pkmn.species.to_s,
      "form"      => pkmn.form,
      "nature_id" => (pkmn.nature_id.to_s rescue nil),
      "ability_index" => (pkmn.ability_index rescue 0),
      "abilities" => abil,
      "item_id"   => (pkmn.item_id ? pkmn.item_id.to_s : nil rescue nil),
      "move_ids"  => (pkmn.moves || []).map { |m| m.id.to_s },
      "iv"        => STATS.map { |s| (pkmn.iv[s] rescue 0) },
      "ev"        => STATS.map { |s| (pkmn.ev[s] rescue 0) },
      "gender"    => (pkmn.gender rescue 2),
      "happiness" => (pkmn.happiness rescue 0),
      "learnset"  => learn.uniq
    }.merge(field_fields(pkmn))
  end

  def sym(v)
    return nil if v.nil? || v.to_s.empty?
    v.to_s.to_sym
  end

  def run(cmd)
    op = cmd["op"]
    case op
    when "money"
      $Trainer.money = cmd["value"].to_i
      "Money set to #{$Trainer.money}"
    when "item"
      id = sym(cmd["id"]); qty = cmd["qty"].to_i
      raise "Unknown item" if !GameData::Item.exists?(id)
      if qty >= 0
        $PokemonBag.pbStoreItem(id, qty) ? "Added #{qty}x #{GameData::Item.get(id).name}" : "Bag is full"
      else
        $PokemonBag.pbDeleteItem(id, -qty)
        "Removed #{-qty}x #{GameData::Item.get(id).name}"
      end
    when "heal"
      $Trainer.party.each { |p| p.heal }
      "Party fully healed"
    when "rare_candy_all"
      lvl = cmd["level"].to_i
      $Trainer.party.each { |p| next if p.egg?; p.level = [lvl, p.level].max; p.calc_stats }
      "Party raised to at least level #{lvl}"
    when "repel"
      $PokemonGlobal.repel = cmd["steps"].to_i
      $PokemonGlobal.repel > 0 ? "Repel active: #{$PokemonGlobal.repel} steps" : "Repel off"
    when "speed"
      sp = [[cmd["value"].to_i, 1].max, 5].min
      $GameSpeed = sp
      $frame = 0
      save_speed_setting(sp) rescue nil
      "Game speed #{sp}x"
    when "noclip"
      $game_player.through = !!cmd["on"]
      $game_player.through ? "Walk through walls ON" : "Walk through walls OFF"
    when "next_encounter"
      sp = cmd["species"]
      if sp && !sp.to_s.empty?
        raise "Unknown species" if !GameData::Species.exists?(sp.to_sym)
        @force_species = GameData::Species.get(sp.to_sym).id
      else
        @force_species = nil
      end
      @force_shiny = !!cmd["shiny"]
      (@force_species ? "Wild Pokémon: #{GameData::Species.get(@force_species).name}" : "Wild Pokémon: normal") + (@force_shiny ? " (shiny)" : "")
    when "pkmn_add"
      sp = sym(cmd["species"]); raise "Unknown species" if !GameData::Species.exists?(sp)
      pk = Pokemon.new(sp, [[cmd["level"].to_i, 1].max, GameData::GrowthRate.max_level].min)
      pk.shiny = true if cmd["shiny"]
      pk.calc_stats
      pbAddPokemonSilent(pk) ? "#{pk.name} added" + ($Trainer.party.length >= Settings::MAX_PARTY_SIZE ? " (sent to PC if party was full)" : "") : "No space left"
    when "pkmn_edit"
      pk = $Trainer.party[cmd["slot"].to_i]
      raise "No Pokémon in that slot" if !pk
      f = cmd["fields"] || {}
      if f["species"] && f["species"] != pk.species.to_s
        s = sym(f["species"]); raise "Unknown species" if !GameData::Species.exists?(s)
        data = GameData::Species.get(s)
        pk.species = data.species
        pk.form = data.form if data.form != 0
      end
      pk.form = f["form"].to_i if f.has_key?("form") && f["form"] && f["form"].to_i != pk.form
      pk.level = [[f["level"].to_i, 1].max, GameData::GrowthRate.max_level].min if f["level"]
      pk.nature = sym(f["nature"]) if f["nature"]
      pk.ability_index = f["ability_index"].to_i if f.has_key?("ability_index")
      pk.instance_variable_set(:@ability, nil) if f.has_key?("ability_index")
      pk.item = (f["item"].to_s.empty? ? nil : sym(f["item"])) if f.has_key?("item")
      pk.shiny = !!f["shiny"] if f.has_key?("shiny")
      pk.happiness = [[f["happiness"].to_i, 0].max, 255].min if f["happiness"]
      pk.name = f["name"].to_s[0, Pokemon::MAX_NAME_SIZE] if f["name"] && !f["name"].empty?
      pk.gender = f["gender"].to_i if f.has_key?("gender") && [0, 1].include?(f["gender"].to_i)
      if f["iv"]
        STATS.each_with_index { |s, i| pk.iv[s] = [[f["iv"][i].to_i, 0].max, 31].min }
      end
      if f["ev"]
        STATS.each_with_index { |s, i| pk.ev[s] = [[f["ev"][i].to_i, 0].max, 252].min }
      end
      if f["moves"]
        ids = f["moves"].map { |m| sym(m) }.compact.select { |m| GameData::Move.exists?(m) }.uniq[0, 4]
        if !ids.empty?
          pk.forget_all_moves
          ids.each { |m| pk.learn_move(m) }
        end
      end
      pk.calc_stats
      pk.heal if f["heal"]
      "#{pk.name} updated"
    when "use_evo_item"
      item = sym(cmd["item"])
      raise "Unknown item" if !item || !GameData::Item.exists?(item)
      iname = GameData::Item.get(item).name
      raise "No #{iname} in your bag" if !$PokemonBag.pbHasItem?(item)
      pk = find_pokemon(cmd["pid"].to_i)
      raise "Pokémon not found" if !pk
      raise "#{pk.name} can't evolve with #{iname} right now" if !pk.check_evolution_on_use_item(item)
      before = pk.species
      pbUseItemOnPokemon(item, pk, ItemScene.new(@pc_scene))
      pk.species != before ? "Evolved into #{pk.speciesName}!" : "#{pk.name} did not evolve"
    when "sort_boxes"
      sort_boxes(cmd["by"].to_s, !!cmd["reverse"])
    else
      ret = field_run(op, cmd)   # field / quality-of-life actions (below)
      raise "Unknown command #{op}" if ret.nil?
      ret
    end
  end

  # Sorts everything in the PC, starting at box 1. Eggs go last, the party stays put.
  # by: "number" or "type" (first type, then number)
  def sort_boxes(by, reverse)
    st = $PokemonStorage
    raise "No PC storage" if !st
    if @pc_scene
      held = (@pc_scene.instance_variable_get(:@screen).pbHeldPokemon rescue nil)
      raise "Put down the Pokémon you are holding first" if held
    end
    slots = []
    (0...st.maxBoxes).each { |b| (0...st.maxPokemon(b)).each { |i| slots.push([b, i]) } }
    mons = slots.map { |b, i| st[b, i] }.compact
    raise "Your boxes are empty" if mons.empty?
    order = {}
    mons.each_with_index { |p, k| order[p.object_id] = k }
    num = proc { |p| (p.species_data.id_number rescue 0) }
    tnum = proc { |p| (GameData::Type.get(p.type1).id_number rescue 99) }
    eggs, rest = mons.partition { |p| p.egg? }
    rest = rest.sort_by do |p|
      base = [num.call(p), (p.form rescue 0), -p.level]
      (by == "type" ? [tnum.call(p)] + base : base) + [order[p.object_id]]
    end
    rest.reverse! if reverse
    sorted = rest + eggs
    raise "Sort check failed, nothing changed" if sorted.length != mons.length
    slots.each_with_index { |(b, i), k| st[b, i] = sorted[k] }
    after = slots.map { |b, i| st[b, i] }.compact.length
    raise "Sort check failed (#{after}/#{mons.length})" if after != mons.length
    last_box = slots[mons.length - 1][0] + 1
    "Sorted #{mons.length} Pokémon by #{by == "type" ? "type" : "Pokédex number"}#{reverse ? " (reversed)" : ""} into box 1#{last_box > 1 ? "–#{last_box}" : ""}"
  end

  # party first, then the boxes
  def find_pokemon(pid)
    ($Trainer.party || []).each { |p| return p if p && p.personalID == pid }
    st = $PokemonStorage
    if st
      (0...st.maxBoxes).each do |b|
        (0...st.maxPokemon(b)).each { |i| p = st[b, i]; return p if p && p.personalID == pid }
      end
    end
    nil
  end

  # Fake party screen for when the game's item code runs from the app. Messages go to
  # the normal message box, or to the box screen's own one inside the PC (its sprites
  # get rebuilt afterwards).
  class ItemScene
    def initialize(pc = nil); @pc = pc; end
    def pbDisplay(msg); @pc ? @pc.pbDisplay(msg) : pbMessage(msg); end
    def pbConfirm(msg); pbConfirmMessage(msg); end
    def pbUpdate; @pc.update if @pc; end
    def pbHardRefresh; @pc.pbHardRefresh if @pc; end
    def pbRefresh; @pc.pbRefresh if @pc; end
    def method_missing(*_args); nil; end
  end

  # evolutions open a scene, so wait for events and messages to finish
  def busy?
    ($game_system.map_interpreter.running? rescue false) ||
      ($game_temp.message_window_showing rescue false) ||
      ($game_player.move_route_forcing rescue false)
  end

  PC_OPS = ["use_evo_item", "sort_boxes"]   # may run while the PC box is open

  # moves cmd.json out of the way and returns what was in it (nil = nothing)
  def take_cmd_file(_unused)
    work = CMD_FILE + ".work"
    File.rename(CMD_FILE, work)
    t = File.open(work, "rb") { |f| f.read }
    File.delete(work) rescue nil
    t
  rescue
    (File.delete(CMD_FILE) rescue nil)
    nil
  end

  # pc_scene is set when called from the open PC box. Only item evolutions and sorting
  # run there, the rest stays in cmd.json until you're back on the map.
  # true = something was processed
  def process_commands(pc_scene = nil)
    return false if !File.exist?(CMD_FILE)
    text = File.open(CMD_FILE, "rb") { |f| f.read }
    data = parse_json(text.dup.force_encoding("UTF-8")) rescue nil
    cmds = (data.is_a?(Array) ? data : [data]).compact
    # "open PC" while it's already open would reopen it as soon as you leave, so answer
    # it now instead of queueing it
    pc_open = pc_scene || (defined?(DualScreenPC) && DualScreenPC.open?)
    if pc_open && cmds.any? { |c| c.is_a?(Hash) && ["pc_open", "pc_items"].include?(c["op"]) }
      dropped = cmds.select { |c| c.is_a?(Hash) && ["pc_open", "pc_items"].include?(c["op"]) }
      rest = cmds - dropped
      take_cmd_file(rest)
      DualScreenExport.write_file(RESULT_FILE, DualScreenExport.json({ "t" => Time.now.to_f,
        "results" => dropped.map { |c| { "id" => c["id"], "ok" => false, "msg" => "The PC is already open" } } }))
      return true if rest.empty?
      cmds = rest
      text = DualScreenExport.json(rest)
      DualScreenExport.write_file(CMD_FILE, text)
    end
    if pc_scene
      return false if cmds.empty? || cmds.any? { |c| !c.is_a?(Hash) || !PC_OPS.include?(c["op"]) }
    elsif (text.include?("use_evo_item") || cmds.any? { |c| c.is_a?(Hash) && UI_OPS.include?(c["op"]) }) && busy?
      return false
    end
    # rename first, then read again: the app may have added commands in the meantime
    newer = take_cmd_file(nil)
    if newer && newer != text
      data = parse_json(newer.dup.force_encoding("UTF-8")) rescue nil
      cmds = (data.is_a?(Array) ? data : [data]).compact
      cmds = cmds.select { |c| c.is_a?(Hash) && PC_OPS.include?(c["op"]) } if pc_scene
    end
    @pc_scene = pc_scene
    results = []
    done = {}
    cmds.each do |c|
      next if !c.is_a?(Hash)
      # double tap = same command twice
      key = c["op"] == "use_evo_item" ? [c["op"], c["pid"], c["item"]] : (UI_OPS.include?(c["op"]) ? [c["op"], c["pid"], c["item"]] : nil)
      if key
        next if done[key]
        done[key] = true
      end
      begin
        msg = run(c)
        results.push({ "id" => c["id"], "ok" => true, "msg" => msg.to_s })
      rescue Exception => e
        raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
        results.push({ "id" => c["id"], "ok" => false, "msg" => e.message.to_s })
      end
    end
    pbSEPlay("GUI save choice") rescue nil
    DualScreenExport.write_file(RESULT_FILE, DualScreenExport.json({ "t" => Time.now.to_f, "results" => results }))
    DualScreenExport.force
    true
  ensure
    @pc_scene = nil
  end

  def update
    @frame += 1
    now = (System.uptime rescue Time.now.to_f)
    # fast-forward runs several logic ticks per drawn frame, so count both
    @fps_t ||= now
    @fps_fc ||= Graphics.frame_count
    @fps_frames += 1
    # slowest frame in ms, also while walking
    if @last_tick
      gap = (now - @last_tick) * 1000.0
      @worst = gap if gap > (@worst || 0) && gap < 5000
      @walk_worst = gap if gap > (@walk_worst || 0) && gap < 5000 && $game_player && $game_player.moving?
    end
    @last_tick = now
    if now - @fps_t >= 2.0 && DualScreenExport.idle?
      dt = now - @fps_t
      drawn = (Graphics.frame_count - @fps_fc) / dt
      DualScreenExport.write_file(PERF_FILE, DualScreenExport.json({
        "fps" => drawn.round(1), "logic" => (@fps_frames / dt).round(1),
        "target" => Graphics.frame_rate, "speed" => ($GameSpeed || 1),
        "worst_ms" => (@worst || 0).round(1), "walk_worst_ms" => (@walk_worst || 0).round(1),
        "t" => Time.now.to_f }))
      @fps_t = now; @fps_frames = 0; @fps_fc = Graphics.frame_count; @worst = 0; @walk_worst = 0
    end
    return if @frame % 20 != 0
    return if !DualScreenExport.idle?
    export_editor if !@editor_done && $Trainer
    field_tick if $Trainer
    process_commands if $Trainer
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end
end

class Scene_Map
  alias __dscheats_update update unless method_defined?(:__dscheats_update)
  def update
    __dscheats_update
    DualScreenCheats.update
  end
end

DualScreenHooks.register("PokemonEncounters", :choose_wild_pokemon) do |enc, orig, args, blk|
  ret = enc.send(orig, *args, &blk)
  sp = DualScreenCheats.force_species
  ret = [sp, ret[1]] if ret && sp
  DualScreenCheats.apply_pin(args[0], ret)
end

alias __dscheats_pbGenerateWildPokemon pbGenerateWildPokemon unless defined?(__dscheats_pbGenerateWildPokemon)
def pbGenerateWildPokemon(*args)
  pkmn = __dscheats_pbGenerateWildPokemon(*args)
  pkmn.shiny = true if pkmn && DualScreenCheats.force_shiny
  pkmn
end

module DualScreenExport
  class << self
    alias __cheats_party_info party_info unless method_defined?(:__cheats_party_info)
  end
  def self.party_info
    list = __cheats_party_info
    ($Trainer.party || []).each_with_index do |pk, i|
      next if !list[i]
      list[i].merge!(DualScreenCheats.editor_fields(pk)) rescue nil
    end
    list
  end
end

# Everything the app can do in the field: wild pin, PC anywhere, Pokémon Center stuff,
# items, trade evolutions without a partner, hatching, wild alerts and the level cap.
# field.json holds the settings and the last wild alert.
module DualScreenCheats
  FIELD_FILE = DualScreenExport::DIR + "/field.json"
  # these open a screen or message, so they wait until no event runs
  UI_OPS = ["pc_open", "pc_items", "relearn", "teach_tm", "use_item", "give_item", "take_item",
            "trade_evolve", "hatch", "nickname"]
  TIME_SUFFIXES = ["Day", "Night", "Morning", "Afternoon", "Evening"]

  # "give everything" buttons: group => pocket number
  GIVE_POCKETS = { "medicine" => 2, "balls" => 3, "tms" => 4, "berries" => 5, "battle" => 7 }
  # Fire Ash only uses TM01-TM135. The HMs, the TRs and TM00 are leftovers in the item list:
  # no event or shop has them.
  UNUSED_MACHINES = /\A(?:HM\d+|TR\d+|TM00)\z/
  # Key items that are handy and that no story event waits for. Tickets, passes, the
  # Silph Scope, Secret Potion, GS Ball... are left out on purpose.
  USEFUL_KEY_ITEMS = [:BICYCLE, :OLDROD, :GOODROD, :SUPERROD, :ITEMFINDER, :DOWSINGMACHINE, :POKERADAR,
    :TOWNMAP, :INFINITEROPE, :POKEMONBOXLINK, :SPRAYDUCK, :SPRINKLOTAD, :WAILMERPAIL,
    :OVALCHARM, :SHINYCHARM, :EXPCHARM, :CATCHINGCHARM, :MEGARING, :ZRING, :ZPOWERRING, :DYNAMAXBAND,
    :GRACIDEA, :DNASPLICERS, :REVEALGLASS, :PRISONBOTTLE, :NSOLARIZER, :NLUNARIZER, :REINSOFUNITY,
    :ROTOMCATALOG, :ZYGARDECUBE]

  @pin = nil          # { "sp", "method", "min", "max", "map" } (session only)
  @level_cap = nil    # Integer or nil (kept in field.json)
  @alert_on = true
  @alert = nil        # last wild alert { "t", "msg", "kind" }
  @enc_off = false    # no wild encounters while walking (kept in field.json)
  @catch_all = false  # every ball catches (kept in field.json)
  @exp_limit = nil    # set while pbGainExpOne runs with a level cap
  @field_loaded = false
  @field_written = false

  class << self
    attr_accessor :exp_limit
    attr_reader :pin, :level_cap, :alert_on, :enc_off, :catch_all
  end

  module_function

  def load_field
    @field_loaded = true
    return if !File.exist?(FIELD_FILE)
    d = parse_json(File.open(FIELD_FILE, "rb") { |f| f.read }.force_encoding("UTF-8")) rescue nil
    return if !d.is_a?(Hash)
    @level_cap = d["cap"].to_i > 0 ? d["cap"].to_i : nil
    @alert_on = d["alert_on"] != false
    @enc_off = d["enc_off"] == true
    @catch_all = d["catch_all"] == true
  rescue
  end

  def write_field
    @field_written = true
    DualScreenExport.write_file(FIELD_FILE, DualScreenExport.json({
      "t" => Time.now.to_f, "pin" => @pin, "cap" => @level_cap, "alert_on" => @alert_on, "alert" => @alert,
      "enc_off" => @enc_off, "catch_all" => @catch_all,
      "groups" => GIVE_POCKETS.keys + ["key"], "clean_tms" => true }))
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end

  # every 20 frames on the overworld, also drops the pin after a map change
  def field_tick
    load_field if !@field_loaded
    if @pin && $game_map && $game_map.map_id != @pin["map"]
      @pin = nil
      write_field
    end
    write_field if !@field_written
  end

  # the next encounters with that method on this map become the pinned species
  def enc_base(t)
    t = t.to_s
    TIME_SUFFIXES.each { |s| return t[0, t.length - s.length] if t.length > s.length && t.end_with?(s) }
    t
  end

  def apply_pin(enc_type, ret)
    pin = @pin
    return ret if !pin || !ret
    return ret if !$game_map || $game_map.map_id != pin["map"]   # field_tick clears it
    return ret if enc_type && enc_base(enc_type) != enc_base(pin["method"])
    lo = pin["min"].to_i; hi = [pin["max"].to_i, lo].max
    lv = lo > 0 ? lo + rand(hi - lo + 1) : ret[1]
    [pin["sp"].to_sym, lv]
  rescue
    ret
  end

  def item_use_info(it)
    h = { "fu" => (it.field_use rescue 0), "hold" => (it.can_hold? rescue false) }
    h["out"] = true if (ItemHandlers.hasOutHandler(it.id) rescue false)
    h["useon"] = true if (ItemHandlers.hasUseOnPokemon(it.id) rescue false) || (it.is_machine? rescue false)
    h["move"] = it.move.to_s if (it.is_machine? rescue false) && it.move
    h
  end

  # TMs from the bag it can still learn
  def field_fields(pkmn)
    return {} if !pkmn || (pkmn.egg? rescue true)
    ok = []
    bag_machines.each do |item, move|
      ok.push(item.to_s) if !pkmn.hasMove?(move) && (pkmn.compatible_with_move?(move) rescue false)
    end
    { "tm_ok" => ok, "relearn" => (pkmn.can_relearn_move? rescue false) }
  rescue
    {}
  end

  def bag_machines
    ret = []
    ($PokemonBag.pockets || []).each do |pocket|
      (pocket || []).each do |slot|
        d = GameData::Item.try_get(slot[0]) rescue nil
        ret.push([d.id, d.move]) if d && (d.is_machine? rescue false) && d.move
      end
    end
    ret
  rescue
    []
  end

  def party_mon(pid)
    i = ($Trainer.party || []).index { |p| p && p.personalID == pid.to_i }
    raise "Only for Pokémon in your party" if !i
    [$Trainer.party[i], i]
  end

  # One command for a whole group. TMs and key items: one of each you don't have yet.
  # The rest: qty more of each, up to a full slot.
  def give_group(group, qty)
    pocket = GIVE_POCKETS[group]
    raise "Unknown group" if !pocket && group != "key"
    single = !pocket || group == "tms"
    max = (Settings::BAG_MAX_PER_SLOT rescue 999)
    qty = single ? 1 : [[qty.to_i, 1].max, max].min
    n = 0
    GameData::Item.each do |it|
      if pocket
        next if it.pocket != pocket
        next if it.id.to_s =~ UNUSED_MACHINES
      else
        next if !USEFUL_KEY_ITEMS.include?(it.id) && it.id.to_s !~ /IUMZ\z/
      end
      have = $PokemonBag.pbQuantity(it.id)
      add = single ? (have > 0 ? 0 : 1) : [qty, max - have].min
      next if add <= 0
      n += 1 if $PokemonBag.pbStoreItem(it.id, add)
    end
    return (single ? "You already have all of them" : "Everything is already at the maximum") if n == 0
    single ? "Added #{n} new items" : "Added #{qty}x of #{n} items"
  end

  # takes the unused machines out of the bag again
  def remove_unused_machines
    n = 0
    GameData::Item.each do |it|
      next if it.id.to_s !~ UNUSED_MACHINES
      have = $PokemonBag.pbQuantity(it.id)
      n += 1 if have > 0 && $PokemonBag.pbDeleteItem(it.id, have)
    end
    n == 0 ? "No HMs or TRs in your bag" : "Removed #{n} HMs/TRs that Fire Ash doesn't use"
  end

  def need_item(id)
    item = sym(id)
    raise "Unknown item" if !item || !GameData::Item.exists?(item)
    raise "No #{GameData::Item.get(item).name} in your bag" if !$PokemonBag.pbHasItem?(item)
    GameData::Item.get(item)
  end

  # Uses the game's own item code in the real party screen, so it looks the same as
  # using the item from the bag.
  def with_party_screen(idx, help)
    ret = nil
    pbFadeOutIn {
      scene = PokemonParty_Scene.new
      screen = PokemonPartyScreen.new(scene, $Trainer.party)
      screen.pbStartScene(help, false)
      (scene.pbSelect(idx) rescue nil)
      begin
        ret = yield screen
      ensure
        screen.pbEndScene
      end
    }
    ret
  end

  def evolve_scene(pk, newspecies)
    pbFadeOutInWithMusic {
      evo = PokemonEvolutionScene.new
      evo.pbStartScreen(pk, newspecies)
      evo.pbEvolution(false)
      evo.pbEndScreen
    }
  end

  # nil = not one of ours
  def field_run(op, cmd)
    case op
    when "wild_pin"
      sp = cmd["species"]
      if sp.nil? || sp.to_s.empty?
        @pin = nil
        write_field
        return "Wild pin removed"
      end
      raise "Unknown species" if !GameData::Species.exists?(sp.to_sym)
      data = GameData::Species.get(sp.to_sym)
      lo = [cmd["min"].to_i, 1].max
      hi = [cmd["max"].to_i, lo].max
      @pin = { "sp" => data.id.to_s, "method" => cmd["method"].to_s, "min" => lo, "max" => hi,
               "map" => $game_map.map_id, "name" => data.name }
      write_field
      "Pinned: #{data.name} (Lv #{lo == hi ? lo : "#{lo}–#{hi}"}) on this map"
    when "pc_open"
      raise "No PC storage" if !$PokemonStorage
      pbFadeOutIn {
        scene = PokemonStorageScene.new
        screen = PokemonStorageScreen.new(scene, $PokemonStorage)
        screen.pbStartScreen(0)
      }
      "Closed the Pokémon storage"
    when "pc_items"
      begin
        pbPCItemStorage
      ensure
        # its menu leaves this on (a real PC shows a message afterwards, which clears it)
        # and then the player can't move or open the menu any more
        $game_temp.message_window_showing = false
      end
      "Closed the item storage"
    when "relearn"
      pk, = party_mon(cmd["pid"])
      raise "Eggs can't learn moves" if pk.egg?
      raise "#{pk.name} has no moves to relearn" if !pk.can_relearn_move?
      pbRelearnMoveScreen(pk) ? "#{pk.name} learned a move" : "#{pk.name} didn't learn a move"
    when "forget_move"
      pk, = party_mon(cmd["pid"])
      idx = cmd["index"].to_i
      raise "#{pk.name} must keep at least one move" if pk.numMoves <= 1
      m = pk.moves[idx]
      raise "No move in that slot" if !m
      name = m.name
      pk.forget_move_at_index(idx)
      "#{pk.name} forgot #{name}"
    when "nickname"
      pk, = party_mon(cmd["pid"])
      raise "Eggs can't be nicknamed" if pk.egg?
      if cmd["ingame"]
        name = pbEnterPokemonName(_INTL("{1}'s nickname?", pk.speciesName), 0, Pokemon::MAX_NAME_SIZE, "", pk)
      else
        name = cmd["name"].to_s.strip[0, Pokemon::MAX_NAME_SIZE]
      end
      pk.name = (name.nil? || name.empty?) ? nil : name
      "Nickname: #{pk.name}"
    when "teach_tm"
      pk, idx = party_mon(cmd["pid"])
      itm = need_item(cmd["item"])
      raise "#{itm.name} is not a TM/HM" if !itm.is_machine? || !itm.move
      mname = GameData::Move.get(itm.move).name
      raise "Eggs can't learn moves" if pk.egg?
      raise "#{pk.name} already knows #{mname}" if pk.hasMove?(itm.move)
      raise "#{pk.name} can't learn #{mname}" if !pk.compatible_with_move?(itm.move)
      ok = with_party_screen(idx, _INTL("Teach {1}?", mname)) { |s| pbUseItemOnPokemon(itm.id, pk, s) }
      ok ? "#{pk.name} learned #{mname}" : "#{pk.name} did not learn #{mname}"
    when "use_item"
      itm = need_item(cmd["item"])
      if cmd["pid"].nil?
        ret = pbUseItem($PokemonBag, itm.id)
        pbUseKeyItemInField(itm.id) if ret == 2
        return ret.to_i > 0 ? "Used #{itm.name}" : "#{itm.name} was not used"
      end
      pk, idx = party_mon(cmd["pid"])
      raise "#{itm.name} can't be used on a Pokémon" if !pbCanUseOnPokemon?(itm.id)
      raise "Items can't be used on an Egg" if !pbCheckUseOnPokemon(itm.id, pk, nil)
      before = pk.species
      ok = with_party_screen(idx, _INTL("Use on which Pokémon?")) { |s| pbUseItemOnPokemon(itm.id, pk, s) }
      next_msg = pk.species != before ? " – it evolved into #{pk.speciesName}!" : ""
      ok ? "Used #{itm.name} on #{pk.name}#{next_msg}" : "#{itm.name} had no effect on #{pk.name}"
    when "give_item"
      pk, idx = party_mon(cmd["pid"])
      itm = need_item(cmd["item"])
      raise "The #{itm.name} can't be held" if !itm.can_hold?
      raise "Eggs can't hold items" if pk.egg?
      ok = with_party_screen(idx, _INTL("Give to which Pokémon?")) { |s| pbGiveItemToPokemon(itm.id, pk, s, idx) }
      ok ? "#{pk.name} is holding the #{itm.name}" : "Nothing changed"
    when "take_item"
      pk, idx = party_mon(cmd["pid"])
      raise "#{pk.name} isn't holding anything" if !pk.hasItem?
      name = GameData::Item.get(pk.item_id).name rescue pk.item.to_s
      ok = with_party_screen(idx, _INTL("Take the held item?")) { |s| pbTakeItemFromPokemon(pk, s) }
      ok ? "Took the #{name} from #{pk.name}" : "Nothing changed"
    when "trade_evolve"
      pk = find_pokemon(cmd["pid"].to_i)
      raise "Pokémon not found" if !pk
      raise "Eggs can't evolve" if pk.egg?
      newsp = (pk.check_evolution_on_trade(pk) rescue nil)
      # trade for a certain species: just pretend the partner is there
      if !newsp && !(pk.hasItem?(:EVERSTONE) rescue false)
        ev = (pk.species_data.get_evolutions(true) rescue []).find { |e| e[1] == :TradeSpecies && !e[3] }
        newsp = ev[0] if ev
      end
      raise "#{pk.name} can't evolve by trade right now" if !newsp
      before = pk.species
      evolve_scene(pk, newsp)
      pk.species != before ? "#{GameData::Species.get(before).name} evolved into #{pk.speciesName}!" : "#{pk.name} did not evolve"
    when "hatch"
      pk, = party_mon(cmd["pid"])
      raise "That is not an Egg" if !pk.egg?
      pk.steps_to_hatch = 0
      pbHatch(pk)
      "#{pk.speciesName} hatched!"
    when "level_cap"
      n = cmd["cap"].to_i
      @level_cap = n > 0 ? [n, (GameData::GrowthRate.max_level rescue 100)].min : nil
      write_field
      @level_cap ? "Level cap: Lv #{@level_cap}" : "Level cap off"
    when "encounters"
      @enc_off = !cmd["on"]
      write_field
      @enc_off ? "Wild encounters off" : "Wild encounters on"
    when "give_group"
      give_group(cmd["group"].to_s, cmd["qty"])
    when "clean_tms"
      remove_unused_machines
    when "catch_all"
      @catch_all = cmd["on"] ? true : false
      write_field
      @catch_all ? "Every ball catches now" : "Normal catch chances"
    when "rebattle", "grow"
      raise "The rebattle plugin is not installed" if !defined?(DualScreenRebattle)
      DualScreenRebattle.command(cmd)
    when "battle_use", "bag_use", "bag_give", "bag_take"
      raise "The bag plugin is not installed" if !defined?(DualScreenItems)
      DualScreenItems.command(cmd)
    when "field_alert"
      @alert_on = !!cmd["on"]
      write_field
      @alert_on ? "Wild alert banner on" : "Wild alert banner off"
    else
      nil
    end
  end

  # called around pbGainExpOne
  def capped_exp(battle, orig, args, blk)
    cap = @level_cap
    pkmn = (battle.pbParty(0)[args[0]] rescue nil) if cap
    return battle.send(orig, *args, &blk) if !cap || !pkmn
    if pkmn.level >= cap
      (pkmn.calc_stats rescue nil)   # EVs from this foe still count
      return nil
    end
    @exp_limit = (pkmn.growth_rate.minimum_exp_for_level(cap) rescue nil)
    begin
      battle.send(orig, *args, &blk)
    ensure
      @exp_limit = nil
    end
  end

  # banner at the start of a wild battle, no message box
  def wild_alert(battle)
    return if !@alert_on || !(battle.wildBattle? rescue false)
    foes = (battle.pbParty(1) rescue []).compact
    shiny = foes.find { |p| (p.shiny? rescue false) }
    fresh = foes.find { |p| !(($Trainer.pokedex.owned?(p.species)) rescue true) }
    return if !shiny && !fresh
    pk = shiny || fresh
    name = (GameData::Species.get(pk.species).name rescue pk.name)
    if shiny
      msg = "★ Shiny #{name}!" + (fresh && fresh.equal?(shiny) ? " (not caught yet)" : "")
    else
      msg = "New! #{name} – not caught yet"
    end
    @alert = { "t" => Time.now.to_f, "msg" => msg, "kind" => shiny ? "shiny" : "new",
               "icon" => (GameData::Species.icon_filename_from_pokemon(pk) rescue nil) }
    DualScreenBanner.show(msg, shiny ? :shiny : :new)
    write_field
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    DualScreenExport.log_error(e)
  end
end

# banner at the top of the screen, about 3 seconds
module DualScreenBanner
  H = 34
  DURATION = 3.0
  @sprite = nil

  module_function

  def now; (System.uptime rescue Time.now.to_f); end

  def show(text, kind = :new)
    hide
    w = Graphics.width
    @vp = Viewport.new(0, 0, w, H)
    @vp.z = 999_999
    bmp = Bitmap.new(w, H)
    bg = kind == :shiny ? Color.new(150, 100, 0, 220) : Color.new(20, 70, 120, 220)
    bmp.fill_rect(0, 0, w, H, bg)
    bmp.fill_rect(0, H - 3, w, 3, kind == :shiny ? Color.new(255, 214, 64) : Color.new(120, 200, 255))
    (pbSetSystemFont(bmp) rescue nil)
    bmp.font.color = Color.new(255, 255, 255)
    bmp.draw_text(0, 2, w, H - 5, text, 1)
    @sprite = Sprite.new(@vp)
    @sprite.bitmap = bmp
    @sprite.y = -H
    @t0 = now
  rescue Exception => e
    raise e if e.is_a?(SystemExit) || e.class.name == "Reset"
    hide
    DualScreenExport.log_error(e)
  end

  def update
    return if !@sprite
    el = now - @t0
    return hide if el >= DURATION || el < 0
    @sprite.y = el < 0.25 ? (-H + H * el / 0.25).round : 0
    @sprite.opacity = el > DURATION - 0.5 ? (255 * (DURATION - el) / 0.5).round : 255
  rescue
    hide
  end

  def hide
    (@sprite.bitmap.dispose rescue nil) if @sprite
    (@sprite.dispose rescue nil) if @sprite
    (@vp.dispose rescue nil) if @vp
    @sprite = nil; @vp = nil
    nil
  end

  def visible?; !@sprite.nil?; end
end

module Graphics
  class << self
    if method_defined?(:update) && !method_defined?(:__dsbanner_update)
      alias __dsbanner_update update
      def update(*args)
        __dsbanner_update(*args)
        DualScreenBanner.update
      end
    end
  end
end

DualScreenHooks.register("PokeBattle_Battle", :pbStartBattleSendOut) do |battle, orig, args, blk|
  DualScreenCheats.wild_alert(battle)
  battle.send(orig, *args, &blk)
end

DualScreenHooks.register("PokeBattle_Battle", :pbGainExpOne) do |battle, orig, args, blk|
  DualScreenCheats.capped_exp(battle, orig, args, blk)
end

# the cap limits the EXP total while pbGainExpOne runs
if defined?(GameData::GrowthRate)
  class GameData::GrowthRate
    alias __dscap_add_exp add_exp unless method_defined?(:__dscap_add_exp)
    def add_exp(exp1, exp2)
      ret = __dscap_add_exp(exp1, exp2)
      lim = DualScreenCheats.exp_limit
      ret = [ret, [lim, exp1].max].min if lim
      ret
    end
  end
end

# Only stops encounters from walking and surfing. Fishing, Rock Smash, Headbutt and
# story battles don't pass through here.
DualScreenHooks.register("PokemonEncounters", :encounter_triggered?) do |enc, orig, args, blk|
  by_step = args.length < 3 || args[2]
  (by_step && DualScreenCheats.enc_off) ? false : enc.send(orig, *args, &blk)
end

# 4 shakes = caught. The Safari Zone has its own battle class; the Bug Contest uses the
# normal one. A trainer's Pokemon never gets here: the game blocks the ball before this.
["PokeBattle_Battle", "PokeBattle_SafariZone"].each do |k|
  DualScreenHooks.register(k, :pbCaptureCalc) do |battle, orig, args, blk|
    DualScreenCheats.catch_all ? 4 : battle.send(orig, *args, &blk)
  end
end
