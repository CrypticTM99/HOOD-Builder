extends RefCounted

var host: Node
var _injected := false
var _btn: BaseButton = null
var _tries := 0


func setup(h: Node) -> void:
	host = h


func try_inject() -> bool:
	if _injected and _btn != null and is_instance_valid(_btn) and _btn.is_inside_tree():
		_style(_btn)
		return true
	_injected = false
	_tries += 1
	var ui = host.get_node_or_null("/root/UIManager")
	if ui == null:
		return false
	var phone: Control = _resolve_phone(ui)
	if phone == null:
		return false
	var grid := _find_apps_grid(phone)
	if grid == null:
		return false
	for c in grid.get_children():
		if String(c.name) == "StagingBuilderApp" or String(c.name) == "BuilderApp":
			_btn = c as BaseButton
			if _btn:
				_wire(_btn)
				_style(_btn)
				_injected = true
				return true
	var template: BaseButton = null
	for c in grid.get_children():
		if c is BaseButton:
			template = c
			break
	var btn: BaseButton
	if template != null:
		btn = template.duplicate() as BaseButton
	else:
		btn = Button.new()
		btn.custom_minimum_size = Vector2(72, 72)
	btn.name = "BuilderApp"
	for conn in btn.pressed.get_connections():
		btn.pressed.disconnect(conn["callable"])
	_wire(btn)
	_style(btn)
	grid.add_child(btn)
	if grid.get_child_count() > 1:
		grid.move_child(btn, mini(2, grid.get_child_count() - 1))
	_btn = btn
	_injected = true
	host.log_line("phone: BUILDER tile ready")
	return true


func _wire(btn: BaseButton) -> void:
	for conn in btn.pressed.get_connections():
		btn.pressed.disconnect(conn["callable"])
	btn.pressed.connect(_on_pressed)


func _style(btn: BaseButton) -> void:
	if btn == null or not is_instance_valid(btn):
		return
	var tex := _make_icon()
	if btn is Button:
		var b := btn as Button
		b.text = "BUILDER"
		b.icon = tex
		b.expand_icon = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		b.align = HORIZONTAL_ALIGNMENT_CENTER
	btn.tooltip_text = "BUILDER"
	_paint_children(btn, tex)


func _paint_children(n: Node, tex: Texture2D) -> void:
	if n is TextureRect:
		(n as TextureRect).texture = tex
		(n as TextureRect).expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		(n as TextureRect).stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	elif n is Sprite2D:
		(n as Sprite2D).texture = tex
	elif n is Label:
		(n as Label).text = "BUILDER"
	elif n is RichTextLabel:
		(n as RichTextLabel).text = "BUILDER"
	for c in n.get_children():
		_paint_children(c, tex)


func _make_icon() -> Texture2D:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.08, 0.09, 0.11, 1))
	# frame
	for x in 64:
		img.set_pixel(x, 0, Color(0.85, 0.85, 0.88))
		img.set_pixel(x, 63, Color(0.85, 0.85, 0.88))
		img.set_pixel(0, x, Color(0.85, 0.85, 0.88))
		img.set_pixel(63, x, Color(0.85, 0.85, 0.88))
	# simple brick / build mark
	for y in range(18, 46):
		for x in range(14, 50):
			var on := false
			if y >= 18 and y <= 22:
				on = true
			elif y >= 30 and y <= 34:
				on = true
			elif y >= 42 and y <= 46:
				on = true
			elif x >= 14 and x <= 18:
				on = true
			elif x >= 30 and x <= 34:
				on = true
			elif x >= 46 and x <= 50:
				on = true
			if on:
				img.set_pixel(x, y, Color(0.92, 0.92, 0.95))
	var tex := ImageTexture.create_from_image(img)
	return tex


func _on_pressed() -> void:
	if host and host.has_method("open_ui"):
		host.open_ui()


func _resolve_phone(ui: Node) -> Control:
	if "windows" in ui:
		var wins = ui.get("windows")
		if typeof(wins) == TYPE_DICTIONARY:
			for k in [&"phone", "phone", &"PhoneWindow", "PhoneWindow"]:
				if wins.has(k) and wins[k] is Control:
					return wins[k]
			for k in wins.keys():
				if "phone" in str(k).to_lower() and wins[k] is Control:
					return wins[k]
	return _find_name(ui)


func _find_name(from: Node) -> Control:
	if from == null:
		return null
	if "phone" in String(from.name).to_lower() and from is Control:
		return from as Control
	for c in from.get_children():
		var r := _find_name(c)
		if r:
			return r
	return null


func _find_apps_grid(phone: Node) -> Control:
	var grids: Array = []
	_collect(phone, grids, 0)
	var best: Control = null
	var best_score := -1
	for g in grids:
		var score := 0
		var btns := 0
		for c in g.get_children():
			if c is BaseButton:
				btns += 1
		score += btns * 4
		var nm := String(g.name).to_lower()
		if "app" in nm:
			score += 12
		if g is GridContainer:
			score += 6
		if score > best_score and btns >= 1:
			best_score = score
			best = g
	return best


func _collect(n: Node, out: Array, depth: int) -> void:
	if n == null or depth > 12:
		return
	if n is GridContainer or n is Container:
		out.append(n)
	for c in n.get_children():
		_collect(c, out, depth + 1)
