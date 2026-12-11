extends Node

const VERSION := "0.0.8"

var build: RefCounted
var _ui_open := false
var _layer: CanvasLayer
var _panel: PanelContainer
var _body: VBoxContainer
var _pages: Dictionary = {}
var _title: Label
var _status: Label
var _out: TextEdit
var _search_e: LineEdit
var _idx_e: LineEdit
var _path_e: LineEdit
var _model_e: LineEdit
var _map_e: LineEdit
var _tab_btns: Dictionary = {}
var _place_bar: PanelContainer = null
var key_toggle := KEY_F9
var key_noclip := KEY_F6
var key_rotate := KEY_R
var noclip := false
var _noclip_was_collision: Dictionary = {}
var _cfg_path := ""
var _phone_hook = null
var _keys: Node = null
var _phone_timer := 0.0
var _listening := ""
var _listen_btn: Button = null
var _place_mode_active := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_cfg_path = (get_script() as Script).resource_path.get_base_dir().path_join("staging.cfg")
	_load_cfg()
	_boot_build()
	_build_ui()
	_ui_open = false
	if _panel:
		_panel.visible = false
	_install_keys()
	call_deferred("_boot_phone")
	print("[Builder] %s READY" % VERSION)


func _boot_build() -> void:
	var base := (get_script() as Script).resource_path.get_base_dir()
	var path := base.path_join("modules/build.gd")
	var scr = load(path)
	if scr == null:
		push_error("[Builder] build.gd missing")
		return
	build = scr.new()
	build.on_register(self)
	build.max_placed = int(_cfg_val("build", "max_placed", 40))
	build.nudge_step = float(_cfg_val("build", "nudge", 0.25))
	build.rotate_step = float(_cfg_val("build", "rotate_step", 15))
	build.scale_step = float(_cfg_val("build", "scale_step", 0.1))


func log_line(msg: String) -> void:
	print("[Builder] ", msg)


func _process(delta: float) -> void:
	if build != null and build.has_method("tick"):
		build.tick(delta)
	_update_place_slide()
	if noclip:
		_noclip_move(delta)
	# Only force visible cursor when the main panel is fully up and not in place mode.
	# During place, keep free look so we are not trapped on LineEdits.
	var placing := build != null and str(build.mode) == "place"
	if _ui_open and not placing and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_phone_timer += delta
	if _phone_timer >= 1.5:
		_phone_timer = 0.0
		if _phone_hook != null and not (_phone_hook._injected and _phone_hook._btn != null and is_instance_valid(_phone_hook._btn)):
			_phone_hook.try_inject()


func key_event(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if build != null and build.mode == "place" and not _pointer_over_ui():
				_release_focus()
				set_status(build.confirm())
				if _out:
					_out.text = build.status()
				_mark_handled()
				return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			if build != null and build.mode == "place":
				_release_focus()
				set_status(build.cancel())
				_mark_handled()
				return
	if not (event is InputEventKey):
		return
	var e := event as InputEventKey
	if not e.pressed or e.echo:
		return
	var code: int = e.keycode
	var phys: int = e.physical_keycode
	if code == key_toggle or phys == key_toggle:
		toggle_ui()
		_mark_handled()
		return
	if code == key_noclip or phys == key_noclip:
		toggle_noclip()
		_mark_handled()
		return
	if build != null and build.mode == "place":
		if code == key_rotate or phys == key_rotate:
			set_status(build.rotate_ghost(build.rotate_step))
			_mark_handled()
			return
		# arrow keys / WASD-style nudge while placing without stealing text focus
		if code == KEY_LEFT or phys == KEY_LEFT:
			set_status(build.nudge("x", -build.nudge_step))
			_mark_handled()
			return
		if code == KEY_RIGHT or phys == KEY_RIGHT:
			set_status(build.nudge("x", build.nudge_step))
			_mark_handled()
			return
		if code == KEY_UP or phys == KEY_UP:
			set_status(build.nudge("z", -build.nudge_step))
			_mark_handled()
			return
		if code == KEY_DOWN or phys == KEY_DOWN:
			set_status(build.nudge("z", build.nudge_step))
			_mark_handled()
			return
		if code == KEY_PAGEUP or phys == KEY_PAGEUP:
			set_status(build.nudge("y", build.nudge_step))
			_mark_handled()
			return
		if code == KEY_PAGEDOWN or phys == KEY_PAGEDOWN:
			set_status(build.nudge("y", -build.nudge_step))
			_mark_handled()
			return


func _pointer_over_panel() -> bool:
	if _panel == null or not _panel.visible:
		return false
	return _panel.get_global_rect().has_point(_panel.get_global_mouse_position())


func _pointer_over_ui() -> bool:
	if _pointer_over_panel():
		return true
	if _place_bar != null and _place_bar.visible:
		return _place_bar.get_global_rect().has_point(_place_bar.get_global_mouse_position())
	return false


func _release_focus() -> void:
	for le in [_search_e, _idx_e, _path_e, _model_e, _map_e]:
		if le != null and is_instance_valid(le) and le.has_focus():
			le.release_focus()
	var vp := get_viewport()
	if vp:
		vp.gui_release_focus()



func toggle_ui() -> void:
	_ui_open = not _ui_open
	if _panel:
		_panel.visible = _ui_open
	if _ui_open:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_try_hood_theme()
		_show_page("Build")
	else:
		_release_focus()


func open_ui() -> void:
	_ui_open = true
	if _panel:
		_panel.visible = true
		_panel.modulate.a = 1.0
	_try_hood_theme()
	_release_focus()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_show_page("Build")


func close_ui() -> void:
	_ui_open = false
	if _panel:
		_panel.visible = false
	_release_focus()


func set_status(t: String) -> void:
	if _status:
		_status.text = t


func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "BuilderLayer"
	_layer.layer = 120
	_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_layer)

	_panel = PanelContainer.new()
	_panel.name = "BuilderPanel"
	_panel.visible = false
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.custom_minimum_size = Vector2(680, 520)
	_panel.offset_left = -340
	_panel.offset_top = -280
	_panel.offset_right = 340
	_panel.offset_bottom = 280
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.06, 0.07, 0.10, 0.96)
	st.border_color = Color(0.30, 0.78, 0.88, 1.0)
	st.set_border_width_all(2)
	st.set_corner_radius_all(10)
	_panel.add_theme_stylebox_override("panel", st)
	_layer.add_child(_panel)
	_try_hood_theme()

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var header := HBoxContainer.new()
	_title = Label.new()
	_title.text = "Builder  ·  CrypticTM  ·  v%s" % VERSION
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_size_override("font_size", 18)
	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(toggle_ui)
	header.add_child(_title)
	header.add_child(close_btn)
	vbox.add_child(header)

	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	vbox.add_child(tabs)

	_body = VBoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_body)

	_status = Label.new()
	_status.text = "F9 / phone BUILDER · F6 noclip · LMB place · RMB cancel · R rotate"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_status)

	_pages["Build"] = _page_build()
	_pages["Keys"] = _page_keys()
	for name in ["Build", "Keys"]:
		var b := Button.new()
		b.text = name
		b.focus_mode = Control.FOCUS_NONE
		var n: String = name
		b.pressed.connect(func(): _show_page(n))
		tabs.add_child(b)
		_tab_btns[name] = b
	_show_page("Build")
	_build_place_bar()


func _show_page(name: String) -> void:
	for c in _body.get_children():
		_body.remove_child(c)
	if _pages.has(name):
		_body.add_child(_pages[name])
	for k in _tab_btns.keys():
		(_tab_btns[k] as Button).disabled = (str(k) == name)


func _page_build() -> Control:
	var box := VBoxContainer.new()
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)

	var hint := Label.new()
	hint.text = "Filter 3D for placement. Ghost follows aim — click to drop."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	var frow := HBoxContainer.new()
	for fname in ["3d", "all"]:
		var fb := Button.new()
		fb.text = fname.to_upper()
		fb.focus_mode = Control.FOCUS_NONE
		var fcopy: String = str(fname)
		fb.pressed.connect(func(): set_status(build.set_dim_filter(fcopy)))
		frow.add_child(fb)
	box.add_child(frow)

	var srow := HBoxContainer.new()
	_search_e = LineEdit.new()
	_search_e.placeholder_text = "search…"
	_search_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_e.focus_mode = Control.FOCUS_CLICK
	var b_s := Button.new()
	b_s.text = "Search"
	b_s.focus_mode = Control.FOCUS_NONE
	b_s.pressed.connect(func():
		_out.text = build.search(_search_e.text)
		set_status(build.status())
		_release_focus()
	)
	srow.add_child(_search_e)
	srow.add_child(b_s)
	box.add_child(srow)

	var prow := HBoxContainer.new()
	_idx_e = LineEdit.new()
	_idx_e.placeholder_text = "#"
	_idx_e.custom_minimum_size = Vector2(48, 0)
	_idx_e.focus_mode = Control.FOCUS_CLICK
	var b_pick := Button.new()
	b_pick.text = "Pick"
	b_pick.focus_mode = Control.FOCUS_NONE
	b_pick.pressed.connect(func():
		if _idx_e.text.is_valid_int():
			set_status(build.pick_index(_idx_e.text.to_int()))
			_out.text = build.status()
			_release_focus()
	)
	_path_e = LineEdit.new()
	_path_e.placeholder_text = "node path"
	_path_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path_e.focus_mode = Control.FOCUS_CLICK
	var b_path := Button.new()
	b_path.text = "Path"
	b_path.focus_mode = Control.FOCUS_NONE
	b_path.pressed.connect(func():
		set_status(build.pick_path(_path_e.text))
		_out.text = build.status()
		_release_focus()
	)
	prow.add_child(_idx_e)
	prow.add_child(b_pick)
	prow.add_child(_path_e)
	prow.add_child(b_path)
	box.add_child(prow)

	var mrow := HBoxContainer.new()
	_model_e = LineEdit.new()
	_model_e.placeholder_text = "file.glb / file.obj"
	_model_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_model_e.focus_mode = Control.FOCUS_CLICK
	var b_mod := Button.new()
	b_mod.text = "Place model"
	b_mod.focus_mode = Control.FOCUS_NONE
	b_mod.pressed.connect(func():
		set_status(build.place_model(_model_e.text))
		_out.text = build.status()
		_release_focus()
	)
	var b_lm := Button.new()
	b_lm.text = "Models"
	b_lm.focus_mode = Control.FOCUS_NONE
	b_lm.pressed.connect(func():
		_out.text = build.list_models()
		_release_focus()
	)
	mrow.add_child(_model_e)
	mrow.add_child(b_mod)
	mrow.add_child(b_lm)
	box.add_child(mrow)

	var act := HBoxContainer.new()
	for pair in [
		["Place here", func(): set_status(build.confirm()); _release_focus()],
		["Ghost yaw +15", func(): set_status(build.rotate_ghost(build.rotate_step))],
		["Cancel", func(): set_status(build.cancel())],
		["List", func(): _out.text = build.list_placed()],
	]:
		var b := Button.new()
		b.text = str(pair[0])
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(pair[1])
		act.add_child(b)
	box.add_child(act)

	var sel := HBoxContainer.new()
	var sel_e := LineEdit.new()
	sel_e.placeholder_text = "#"
	sel_e.custom_minimum_size = Vector2(48, 0)
	sel_e.focus_mode = Control.FOCUS_CLICK
	var b_sel := Button.new()
	b_sel.text = "Select"
	b_sel.focus_mode = Control.FOCUS_NONE
	b_sel.pressed.connect(func():
		if sel_e.text.is_valid_int():
			set_status(build.select_i(sel_e.text.to_int()))
			_release_focus()
	)
	var b_del := Button.new()
	b_del.text = "Delete"
	b_del.focus_mode = Control.FOCUS_NONE
	b_del.pressed.connect(func(): set_status(build.delete_selected()))
	var b_clr := Button.new()
	b_clr.text = "Clear all"
	b_clr.focus_mode = Control.FOCUS_NONE
	b_clr.pressed.connect(func(): set_status(build.clear_all()))
	sel.add_child(sel_e)
	sel.add_child(b_sel)
	sel.add_child(b_del)
	sel.add_child(b_clr)
	box.add_child(sel)

	var trow := HBoxContainer.new()
	var b_aim := Button.new()
	b_aim.text = "Move to aim"
	b_aim.focus_mode = Control.FOCUS_NONE
	b_aim.pressed.connect(func(): set_status(build.move_to_aim()))
	trow.add_child(b_aim)
	var b_snap := Button.new()
	b_snap.text = "Snap ground"
	b_snap.focus_mode = Control.FOCUS_NONE
	b_snap.pressed.connect(func(): set_status(build.snap_ground()))
	trow.add_child(b_snap)
	for lab_ax in [["X-", "x", -1.0], ["X+", "x", 1.0], ["Y-", "y", -1.0], ["Y+", "y", 1.0], ["Z-", "z", -1.0], ["Z+", "z", 1.0]]:
		var b2 := Button.new()
		b2.text = str(lab_ax[0])
		b2.focus_mode = Control.FOCUS_NONE
		var ax: String = str(lab_ax[1])
		var sign: float = float(lab_ax[2])
		b2.pressed.connect(func(): set_status(build.nudge(ax, build.nudge_step * sign)))
		trow.add_child(b2)
	box.add_child(trow)

	var rrow := HBoxContainer.new()
	for lab in [["RotY -15", "y", -1.0], ["RotY +15", "y", 1.0], ["RotX -15", "x", -1.0], ["RotZ +15", "z", 1.0]]:
		var b3 := Button.new()
		b3.text = str(lab[0])
		b3.focus_mode = Control.FOCUS_NONE
		var ax3: String = str(lab[1])
		var sg: float = float(lab[2])
		b3.pressed.connect(func(): set_status(build.rotate_sel(ax3, build.rotate_step * sg)))
		rrow.add_child(b3)
	box.add_child(rrow)

	var scrow := HBoxContainer.new()
	for labv in [["Scale 0.9", 0.9], ["Scale 1.1", 1.1], ["Scale 1", 1.0]]:
		var b4 := Button.new()
		b4.text = str(labv[0])
		b4.focus_mode = Control.FOCUS_NONE
		var fac: float = float(labv[1])
		if fac == 1.0:
			b4.pressed.connect(func(): set_status(build.set_scale_uniform(1.0)))
		else:
			b4.pressed.connect(func(): set_status(build.scale_by(fac)))
		scrow.add_child(b4)
	var nbtn := Button.new()
	nbtn.text = "Noclip"
	nbtn.focus_mode = Control.FOCUS_NONE
	nbtn.pressed.connect(func(): toggle_noclip())
	scrow.add_child(nbtn)
	box.add_child(scrow)

	box.add_child(_slider_row("nudge", 0.05, 2.0, build.nudge_step, func(v: float):
		build.nudge_step = v
		_save_cfg_val("build", "nudge", v)
	))
	box.add_child(_slider_row("rotate°", 1.0, 90.0, build.rotate_step, func(v: float):
		build.rotate_step = v
		_save_cfg_val("build", "rotate_step", v)
	))
	box.add_child(_slider_row("scale step", 0.05, 0.5, build.scale_step, func(v: float):
		build.scale_step = v
		_save_cfg_val("build", "scale_step", v)
	))

	var map_row := HBoxContainer.new()
	_map_e = LineEdit.new()
	_map_e.text = "default"
	_map_e.placeholder_text = "map name"
	_map_e.custom_minimum_size = Vector2(120, 0)
	_map_e.focus_mode = Control.FOCUS_CLICK
	map_row.add_child(_map_e)
	var b_save := Button.new()
	b_save.text = "Save map"
	b_save.focus_mode = Control.FOCUS_NONE
	b_save.pressed.connect(func():
		_out.text = build.save_maps(_map_e.text)
		set_status(build.status())
		_release_focus()
	)
	var b_load := Button.new()
	b_load.text = "Load map"
	b_load.focus_mode = Control.FOCUS_NONE
	b_load.pressed.connect(func():
		_out.text = build.load_map(_map_e.text)
		set_status(build.status())
		_release_focus()
	)
	var b_maps := Button.new()
	b_maps.text = "List maps"
	b_maps.focus_mode = Control.FOCUS_NONE
	b_maps.pressed.connect(func():
		_out.text = build.list_maps()
		_release_focus()
	)
	map_row.add_child(b_save)
	map_row.add_child(b_load)
	map_row.add_child(b_maps)
	box.add_child(map_row)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 140)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_out = TextEdit.new()
	_out.editable = false
	_out.focus_mode = Control.FOCUS_NONE
	_out.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_out.custom_minimum_size = Vector2(640, 220)
	_out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_out.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(_out)
	box.add_child(scroll)
	return box


func _slider_row(label: String, mn: float, mx: float, start: float, on_change: Callable) -> Control:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(72, 0)
	row.add_child(l)
	var sl := HSlider.new()
	sl.min_value = mn
	sl.max_value = mx
	sl.step = 0.01 if mx <= 1.0 else 0.05
	sl.value = start
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.focus_mode = Control.FOCUS_NONE
	var val := Label.new()
	val.text = "%.2f" % start
	val.custom_minimum_size = Vector2(42, 0)
	sl.value_changed.connect(func(v: float):
		val.text = "%.2f" % v
		on_change.call(v)
	)
	row.add_child(sl)
	row.add_child(val)
	return row


func _page_keys() -> Control:
	var box := VBoxContainer.new()
	box.add_child(_key_row("Menu", "toggle", key_toggle, func(k: int): key_toggle = k))
	box.add_child(_key_row("Noclip", "noclip", key_noclip, func(k: int): key_noclip = k))
	box.add_child(_key_row("Ghost yaw", "rotate", key_rotate, func(k: int): key_rotate = k))
	return box


func _key_row(label: String, cfg_key: String, current: int, apply: Callable) -> Control:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var b := Button.new()
	b.text = OS.get_keycode_string(current)
	b.focus_mode = Control.FOCUS_ALL
	b.pressed.connect(func():
		_listening = cfg_key
		_listen_btn = b
		b.text = "…"
	)
	b.gui_input.connect(func(ev: InputEvent):
		if _listening != cfg_key:
			return
		if ev is InputEventKey and ev.pressed and not ev.echo:
			var code: int = (ev as InputEventKey).keycode
			apply.call(code)
			_save_cfg_val("keys", cfg_key, OS.get_keycode_string(code))
			b.text = OS.get_keycode_string(code)
			_listening = ""
			_listen_btn = null
			_mark_handled()
	)
	row.add_child(b)
	return row


func _build_place_bar() -> void:
	_place_bar = PanelContainer.new()
	_place_bar.name = "PlaceBar"
	_place_bar.visible = false
	_place_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_place_bar.offset_left = -220
	_place_bar.offset_right = 220
	_place_bar.offset_top = -72
	_place_bar.offset_bottom = -16
	var pst := StyleBoxFlat.new()
	pst.bg_color = Color(0.06, 0.07, 0.10, 0.92)
	pst.border_color = Color(0.30, 0.78, 0.88, 1.0)
	pst.set_border_width_all(2)
	pst.set_corner_radius_all(8)
	_place_bar.add_theme_stylebox_override("panel", pst)
	_layer.add_child(_place_bar)

	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 10)
	m.add_theme_constant_override("margin_right", 10)
	m.add_theme_constant_override("margin_top", 8)
	m.add_theme_constant_override("margin_bottom", 8)
	_place_bar.add_child(m)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	m.add_child(row)

	var hint := Label.new()
	hint.text = "PLACE"
	hint.add_theme_font_size_override("font_size", 12)
	row.add_child(hint)

	var mk := func(label: String, cb: Callable) -> void:
		var b := Button.new()
		b.text = label
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(48, 28)
		b.pressed.connect(cb)
		row.add_child(b)

	mk.call("↺", func():
		if build and build.mode == "place":
			set_status(build.rotate_ghost(-build.rotate_step))
	)
	mk.call("↻", func():
		if build and build.mode == "place":
			set_status(build.rotate_ghost(build.rotate_step))
	)
	mk.call("◀", func():
		if build and build.mode == "place":
			set_status(build.nudge("x", -build.nudge_step))
	)
	mk.call("▶", func():
		if build and build.mode == "place":
			set_status(build.nudge("x", build.nudge_step))
	)
	mk.call("▲", func():
		if build and build.mode == "place":
			set_status(build.nudge("z", -build.nudge_step))
	)
	mk.call("▼", func():
		if build and build.mode == "place":
			set_status(build.nudge("z", build.nudge_step))
	)
	mk.call("↑", func():
		if build and build.mode == "place":
			set_status(build.nudge("y", build.nudge_step))
	)
	mk.call("↓", func():
		if build and build.mode == "place":
			set_status(build.nudge("y", -build.nudge_step))
	)
	mk.call("Drop", func():
		if build and build.mode == "place":
			_release_focus()
			set_status(build.confirm())
			if _out:
				_out.text = build.status()
	)
	mk.call("Cancel", func():
		if build and build.mode == "place":
			_release_focus()
			set_status(build.cancel())
	)


func _update_place_slide() -> void:
	if _panel == null:
		return
	var placing: bool = build != null and str(build.mode) == "place"
	var want_fade: bool = placing and _ui_open
	_panel.modulate.a = lerpf(_panel.modulate.a, 0.32 if want_fade else 1.0, 0.14)
	if _place_bar != null:
		_place_bar.visible = placing
		if placing:
			_place_bar.modulate.a = 1.0
	if placing and not _place_mode_active:
		_place_mode_active = true
		_release_focus()
	elif not placing and _place_mode_active:
		_place_mode_active = false


func toggle_noclip() -> void:
	noclip = not noclip
	var p := _player()
	if p == null:
		set_status("no player")
		noclip = false
		return
	if noclip:
		_noclip_was_collision.clear()
		_set_colliders(p, false)
		set_status("noclip on")
	else:
		_set_colliders(p, true)
		set_status("noclip off")


func _set_colliders(n: Node, on: bool) -> void:
	if n is CollisionShape3D:
		var cs := n as CollisionShape3D
		if not on:
			_noclip_was_collision[cs.get_instance_id()] = cs.disabled
			cs.disabled = true
		else:
			var id := cs.get_instance_id()
			cs.disabled = bool(_noclip_was_collision[id]) if _noclip_was_collision.has(id) else false
	if n is CollisionObject3D:
		var co := n as CollisionObject3D
		if not on:
			_noclip_was_collision[co.get_instance_id()] = co.collision_layer
			co.collision_layer = 0
		else:
			var id2 := co.get_instance_id()
			if _noclip_was_collision.has(id2):
				co.collision_layer = int(_noclip_was_collision[id2])
	for c in n.get_children():
		_set_colliders(c, on)


func _noclip_move(delta: float) -> void:
	var p := _player()
	if p == null:
		return
	var cam := _cam()
	var basis := p.global_transform.basis
	if cam != null:
		basis = cam.global_transform.basis
	var dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		dir -= basis.z
	if Input.is_key_pressed(KEY_S):
		dir += basis.z
	if Input.is_key_pressed(KEY_A):
		dir -= basis.x
	if Input.is_key_pressed(KEY_D):
		dir += basis.x
	if Input.is_key_pressed(KEY_SPACE):
		dir += Vector3.UP
	if Input.is_key_pressed(KEY_CTRL):
		dir -= Vector3.UP
	if dir.length() > 0.01:
		dir = dir.normalized()
		var speed := 12.0 if not Input.is_key_pressed(KEY_SHIFT) else 28.0
		p.global_position += dir * speed * delta
		if "velocity" in p:
			p.velocity = Vector3.ZERO


func _player() -> Node3D:
	var p = get_tree().get_first_node_in_group(&"local_player")
	return p if p is Node3D else null


func _cam() -> Camera3D:
	var p := _player()
	if p != null and p.is_inside_tree():
		var vp := p.get_viewport()
		if vp:
			return vp.get_camera_3d()
	return get_tree().root.get_viewport().get_camera_3d()


func _load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(_cfg_path) != OK:
		return
	key_toggle = _parse_key(str(cf.get_value("keys", "toggle", "F9")), KEY_F9)
	key_noclip = _parse_key(str(cf.get_value("keys", "noclip", "F6")), KEY_F6)
	key_rotate = _parse_key(str(cf.get_value("keys", "rotate", "R")), KEY_R)


func _parse_key(s: String, fallback: int) -> int:
	s = s.strip_edges().to_upper()
	var mapped: int = OS.find_keycode_from_string(s)
	if mapped != KEY_NONE:
		return mapped
	return fallback


func _cfg_val(section: String, key: String, default):
	var cf := ConfigFile.new()
	if cf.load(_cfg_path) != OK:
		return default
	return cf.get_value(section, key, default)


func _save_cfg_val(section: String, key: String, value) -> void:
	var cf := ConfigFile.new()
	cf.load(_cfg_path)
	cf.set_value(section, key, value)
	cf.save(_cfg_path)


func _cls(name: String):
	for row in ProjectSettings.get_global_class_list():
		if String(row.get("class", "")) == name:
			var path := String(row.get("path", ""))
			if path != "":
				return load(path)
	return null


func _try_hood_theme() -> void:
	var theme_cls = _cls("UITheme")
	if theme_cls == null:
		return
	var th = null
	if theme_cls.has_method("get_theme"):
		th = theme_cls.get_theme()
	elif "theme" in theme_cls:
		th = theme_cls.get("theme")
	if th is Theme and _panel != null:
		_panel.theme = th


func _mark_handled() -> void:
	if _keys != null and is_instance_valid(_keys):
		_keys.get_viewport().set_input_as_handled()


func _install_keys() -> void:
	var base := (get_script() as Script).resource_path.get_base_dir()
	var path := base.path_join("keys.gd")
	if not ResourceLoader.exists(path):
		return
	_keys = Node.new()
	_keys.name = "BuilderKeys"
	_keys.set_script(load(path))
	_keys.owner_node = self
	get_tree().root.call_deferred("add_child", _keys)
	if not get_tree().root.child_order_changed.is_connected(_ensure_keys_last):
		get_tree().root.child_order_changed.connect(_ensure_keys_last, CONNECT_DEFERRED)


func _ensure_keys_last() -> void:
	if _keys != null and is_instance_valid(_keys) and _keys.get_parent() == get_tree().root:
		get_tree().root.move_child(_keys, -1)


func _boot_phone() -> void:
	var base := (get_script() as Script).resource_path.get_base_dir()
	var path := base.path_join("phone_hook.gd")
	if not ResourceLoader.exists(path):
		return
	var scr = load(path)
	if scr == null:
		return
	_phone_hook = scr.new()
	_phone_hook.setup(self)
	_try_phone()


func _try_phone() -> void:
	if _phone_hook == null:
		return
	if _phone_hook.try_inject():
		return
	if is_inside_tree():
		get_tree().create_timer(1.0).timeout.connect(_try_phone)
