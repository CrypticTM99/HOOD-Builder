extends RefCounted

const MAX_SEARCH := 400
const MAPS_DIR := "user://build_maps"
const MODELS_DIR := "user://build_maps/models"
const MAPS_FILE := "maps.json"

var host: Node
var placed: Array = []
var selected: Node3D = null
var ghost: Node3D = null
var place_template: Node = null
var place_label := ""
var place_glb_rel := ""
var mode := "idle"
var dim_filter := "3d"
var max_placed := 40
var nudge_step := 0.25
var rotate_step := 15.0
var scale_step := 0.1
var show_collision := false
var _ghost_yaw := 0.0
var _aim_smooth := Vector3.ZERO
var _last_aim := Vector3.ZERO
var _search_cache: Array = []
var _status := ""
var _col_root: Node3D = null
var _col_meshes: Array = []


func on_register(h: Node) -> void:
	host = h
	DirAccess.make_dir_recursive_absolute(MAPS_DIR)
	DirAccess.make_dir_recursive_absolute(MODELS_DIR)


func status() -> String:
	return _status


func set_dim_filter(f: String) -> String:
	f = f.strip_edges().to_lower()
	if f not in ["3d", "all"]:
		return "use 3d or all"
	dim_filter = f
	_status = "filter=%s" % dim_filter
	return _status


func set_collision_debug(on: bool) -> String:
	show_collision = on
	if not on:
		_clear_col()
	_status = "collision debug %s" % ("on" if on else "off")
	return _status


func _prune() -> void:
	var keep: Array = []
	for n in placed:
		if n != null and is_instance_valid(n) and n.is_inside_tree():
			keep.append(n)
	placed = keep
	if selected != null and not is_instance_valid(selected):
		selected = null


func count() -> int:
	_prune()
	return placed.size()


func classify(n: Object) -> String:
	if n == null:
		return "other"
	if n is Node3D or n is VisualInstance3D or n is MeshInstance3D:
		return "3d"
	if n is CollisionObject3D or n is CSGShape3D or n is MultiMeshInstance3D:
		return "3d"
	if n is Node2D or n is CanvasItem or n is Control:
		return "2d"
	return "other"


func search(query: String) -> String:
	query = query.strip_edges().to_lower()
	_search_cache.clear()
	var tree := host.get_tree()
	if tree == null:
		return "no tree"
	var hits: Array = []
	var roots: Array = []
	if tree.current_scene:
		roots.append(tree.current_scene)
	var p = tree.get_first_node_in_group(&"local_player")
	if p is Node and (p as Node).get_parent():
		var world = (p as Node).get_parent()
		roots.append(world)
		if world.get_parent():
			roots.append(world.get_parent())
	roots.append(tree.root)
	for r in roots:
		_walk(r, query, hits, 0)
	var seen := {}
	for h in hits:
		var k := str(h.get("path", "")) + "|" + str(h.get("name", ""))
		if seen.has(k):
			continue
		seen[k] = true
		_search_cache.append(h)
		if _search_cache.size() >= MAX_SEARCH:
			break
	var lines: PackedStringArray = PackedStringArray()
	lines.append("search '%s' filter=%s hits=%d" % [query, dim_filter, _search_cache.size()])
	for i in mini(_search_cache.size(), 120):
		var h2: Dictionary = _search_cache[i]
		lines.append("[%d] [%s] %s (%s) %s" % [
			i, str(h2.get("dim", "?")).to_upper(), h2.get("name", "?"), h2.get("kind", "?"), h2.get("path", "")
		])
	_status = "search %d" % _search_cache.size()
	return "\n".join(lines)


func _walk(n: Node, query: String, hits: Array, depth: int) -> void:
	if depth > 16 or hits.size() >= MAX_SEARCH:
		return
	if n == null or not is_instance_valid(n):
		return
	var nm := String(n.name)
	var low := nm.to_lower()
	if "staging" in low or "cipher" in low or n.is_in_group("local_player"):
		for c in n.get_children():
			_walk(c, query, hits, depth + 1)
		return
	var dim := classify(n)
	var path := str(n.get_path())
	var path_l := path.to_lower()
	var cls := n.get_class()
	var match_q := query == "" or query in low or query in path_l or query in cls.to_lower()
	# loose token match: darkroad → dark + road pieces
	if not match_q and query.length() >= 3:
		for part in _split_tokens(query):
			if part.length() >= 3 and (part in low or part in path_l):
				match_q = true
				break
	var take := false
	if dim == "3d":
		take = n is MeshInstance3D or n is MultiMeshInstance3D or n is StaticBody3D or n is RigidBody3D
		take = take or n is AnimatableBody3D or n is CSGShape3D or n is Area3D or n is CollisionObject3D
		take = take or n is GridMap or n is Path3D or n is CSGCombiner3D
		if not take and n is Node3D:
			# any named prop-ish or query match with a mesh under it
			if match_q and (_has_mesh(n) or _looks_name(low) or _looks_name(path_l)):
				take = true
			elif match_q and query != "":
				take = true
	elif dim_filter == "all" and match_q:
		take = true
	if dim_filter == "3d" and dim != "3d":
		take = false
	if take and match_q:
		hits.append({"name": nm, "path": path, "node": n, "dim": dim, "kind": cls})
	for c in n.get_children():
		_walk(c, query, hits, depth + 1)


func _split_tokens(q: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var cur := ""
	for i in q.length():
		var ch := q[i]
		if ch >= "a" and ch <= "z" or ch >= "0" and ch <= "9":
			cur += ch
		else:
			if cur != "":
				out.append(cur)
				cur = ""
	if cur != "":
		out.append(cur)
	# also sliding chunks for darkroad
	if q.length() >= 4:
		for i in range(0, q.length() - 2):
			out.append(q.substr(i, mini(4, q.length() - i)))
	return out


func _looks_name(low: String) -> bool:
	for s in ["road", "street", "asphalt", "path", "sidewalk", "curb", "prop", "door", "crate", "box", "barrel", "fence", "wall", "sign", "chair", "table", "car", "vehicle", "building", "lamp", "bin", "trash", "mesh", "dark"]:
		if s in low:
			return true
	return false


func _has_mesh(n: Node) -> bool:
	if n is MeshInstance3D or n is MultiMeshInstance3D or n is CSGShape3D:
		return true
	for c in n.get_children():
		if c is MeshInstance3D or c is MultiMeshInstance3D:
			return true
	return false


func pick_index(i: int) -> String:
	if i < 0 or i >= _search_cache.size():
		return "bad index"
	var h: Dictionary = _search_cache[i]
	if str(h.get("dim", "")) != "3d" and dim_filter == "3d":
		return "not 3d — switch filter to ALL or pick a 3d hit"
	place_template = h.get("node")
	place_label = str(h.get("name", "?"))
	place_glb_rel = ""
	if place_template == null or not (place_template is Node3D):
		return "no live node"
	mode = "place"
	_ghost_yaw = 0.0
	_spawn_ghost()
	_status = "placing %s — click to drop" % place_label
	return _status


func pick_path(path: String) -> String:
	var n = host.get_tree().root.get_node_or_null(path.strip_edges())
	if n == null or not (n is Node3D):
		return "need Node3D path"
	place_template = n
	place_label = n.name
	place_glb_rel = ""
	mode = "place"
	_ghost_yaw = 0.0
	_spawn_ghost()
	_status = "placing %s — click to drop" % place_label
	return _status


func list_models() -> String:
	DirAccess.make_dir_recursive_absolute(MODELS_DIR)
	var da := DirAccess.open(MODELS_DIR)
	if da == null:
		return "can't open models"
	var lines: PackedStringArray = PackedStringArray()
	lines.append("user://build_maps/models/")
	da.list_dir_begin()
	var fn := da.get_next()
	var i := 0
	while fn != "":
		if not da.current_is_dir():
			var ext := fn.get_extension().to_lower()
			if ext in ["glb", "gltf", "obj"]:
				lines.append("[%d] %s" % [i, fn])
				i += 1
		fn = da.get_next()
	da.list_dir_end()
	if i == 0:
		lines.append("(empty)")
	return "\n".join(lines)


func place_model(file_name: String) -> String:
	file_name = file_name.strip_edges()
	if file_name == "":
		return "name a file"
	var body := _load_model_node(file_name)
	if body == null:
		return "couldn't load %s" % file_name
	place_template = body
	place_label = file_name.get_basename()
	place_glb_rel = file_name
	mode = "place"
	_ghost_yaw = 0.0
	_spawn_ghost()
	_status = "placing model %s — click to drop" % file_name
	return _status


func _load_model_node(file_name: String) -> Node3D:
	var path := MODELS_DIR.path_join(file_name)
	if not FileAccess.file_exists(path):
		path = MODELS_DIR.path_join(file_name.get_file())
	if not FileAccess.file_exists(path):
		return null
	var ext := path.get_extension().to_lower()
	if ext in ["glb", "gltf"]:
		return _load_glb(path, file_name)
	if ext == "obj":
		return _load_obj(path, file_name)
	return null


func _load_glb(path: String, rel: String) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(path, state)
	if err != OK:
		return null
	var root = doc.generate_scene(state)
	if root == null:
		return null
	var body: Node3D
	if root is Node3D:
		body = root
	else:
		body = Node3D.new()
		body.add_child(root)
	body.name = "Model_%s" % rel.get_basename()
	body.set_meta("staging_model", rel)
	return body


func _load_obj(path: String, rel: String) -> Node3D:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var verts: PackedVector3Array = PackedVector3Array()
	var faces: Array = []
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var parts := line.split(" ", false)
		if parts.is_empty():
			continue
		if parts[0] == "v" and parts.size() >= 4:
			verts.append(Vector3(float(parts[1]), float(parts[2]), float(parts[3])))
		elif parts[0] == "f" and parts.size() >= 4:
			var idx: Array = []
			for j in range(1, parts.size()):
				var bit := parts[j].split("/")[0]
				if bit.is_valid_int():
					idx.append(int(bit) - 1)
			if idx.size() >= 3:
				faces.append(idx)
	f.close()
	if verts.is_empty() or faces.is_empty():
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for face in faces:
		for k in range(1, face.size() - 1):
			var a: int = face[0]
			var b: int = face[k]
			var c: int = face[k + 1]
			if a < 0 or b < 0 or c < 0 or a >= verts.size() or b >= verts.size() or c >= verts.size():
				continue
			st.add_vertex(verts[a])
			st.add_vertex(verts[b])
			st.add_vertex(verts[c])
	st.generate_normals()
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var body := Node3D.new()
	body.name = "Model_%s" % rel.get_basename()
	body.add_child(mi)
	body.set_meta("staging_model", rel)
	return body


func _spawn_ghost() -> void:
	_clear_ghost()
	if place_template == null or not is_instance_valid(place_template):
		return
	if not (place_template is Node):
		return
	var d = (place_template as Node).duplicate()
	if not (d is Node3D):
		if d is Node:
			(d as Node).queue_free()
		return
	ghost = d as Node3D
	ghost.name = "StagingGhost"
	ghost.process_mode = Node.PROCESS_MODE_DISABLED
	_kill_physics(ghost)
	_tint(ghost)
	var parent := _world_parent()
	if parent == null:
		ghost.queue_free()
		ghost = null
		return
	parent.add_child(ghost)
	var aim := _aim()
	_aim_smooth = aim
	_last_aim = aim
	ghost.global_position = aim
	ghost.rotation.y = _ghost_yaw
	if show_collision:
		_refresh_col(ghost)


func _kill_physics(n: Node) -> void:
	if n is CollisionShape3D:
		(n as CollisionShape3D).disabled = true
	if n is CollisionObject3D:
		(n as CollisionObject3D).collision_layer = 0
		(n as CollisionObject3D).collision_mask = 0
	if n is RigidBody3D:
		(n as RigidBody3D).freeze = true
	for c in n.get_children():
		_kill_physics(c)


func _tint(n: Node) -> void:
	if n is MeshInstance3D:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.35, 0.85, 0.95, 0.40)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.no_depth_test = true
		(n as MeshInstance3D).material_override = mat
	for c in n.get_children():
		_tint(c)


func _clear_ghost() -> void:
	if ghost != null and is_instance_valid(ghost):
		ghost.queue_free()
	ghost = null
	_clear_col()


func _world_parent() -> Node:
	var p = host.get_tree().get_first_node_in_group(&"local_player")
	if p is Node and (p as Node).get_parent():
		return (p as Node).get_parent()
	return host.get_tree().current_scene


func _player() -> Node3D:
	var p = host.get_tree().get_first_node_in_group(&"local_player")
	if p is Node3D:
		return p
	return null


func _aim() -> Vector3:
	var cam := _cam()
	var origin: Vector3
	var dir: Vector3
	if cam != null:
		origin = cam.global_position
		dir = -cam.global_transform.basis.z
	else:
		var p := _player()
		if p == null:
			return Vector3.ZERO
		origin = p.global_position + Vector3.UP * 1.5
		dir = -p.global_transform.basis.z
	var space := _space()
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * 120.0)
		var excl: Array = []
		var pl := _player()
		if pl is CollisionObject3D:
			excl.append((pl as CollisionObject3D).get_rid())
		if ghost != null and ghost is CollisionObject3D:
			excl.append((ghost as CollisionObject3D).get_rid())
		q.exclude = excl
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			return hit.position
	return origin + dir * 5.0


func _cam() -> Camera3D:
	var p := _player()
	if p != null and p.is_inside_tree():
		var vp := p.get_viewport()
		if vp:
			return vp.get_camera_3d()
	return host.get_tree().root.get_viewport().get_camera_3d()


func _space() -> PhysicsDirectSpaceState3D:
	var p := _player()
	if p != null and p.is_inside_tree():
		var w := p.get_world_3d()
		if w:
			return w.direct_space_state
	return null


func tick(_delta: float) -> void:
	if mode != "place" or ghost == null or not is_instance_valid(ghost):
		if show_collision and selected != null and is_instance_valid(selected):
			_refresh_col(selected)
		return
	var aim := _aim()
	if aim.distance_to(_last_aim) > 0.02:
		_aim_smooth = _aim_smooth.lerp(aim, 0.45)
		_last_aim = aim
	ghost.global_position = _aim_smooth
	ghost.rotation.y = _ghost_yaw
	_kill_physics(ghost)
	if show_collision:
		_refresh_col(ghost)


func rotate_ghost(degrees: float) -> String:
	_ghost_yaw += deg_to_rad(degrees)
	if ghost != null and is_instance_valid(ghost):
		ghost.rotation.y = _ghost_yaw
	_status = "yaw %.1f" % rad_to_deg(_ghost_yaw)
	return _status


func confirm() -> String:
	_prune()
	if placed.size() >= max_placed:
		return "cap %d" % max_placed
	var body: Node3D = null
	if place_glb_rel != "":
		body = _load_model_node(place_glb_rel)
		if body == null and place_template is Node3D:
			var d = (place_template as Node).duplicate()
			if d is Node3D:
				body = d
	elif place_template != null and is_instance_valid(place_template):
		var d2 = (place_template as Node).duplicate()
		if d2 is Node3D:
			body = d2
	if body == null:
		return "nothing to place"
	body.name = "Staged_%d_%s" % [placed.size(), place_label]
	if place_glb_rel != "":
		body.set_meta("staging_model", place_glb_rel)
	if place_template is Node and place_glb_rel == "":
		body.set_meta("staging_source", str((place_template as Node).get_path()))
	var parent := _world_parent()
	if parent == null:
		body.queue_free()
		return "no parent"
	parent.add_child(body)
	if ghost != null and is_instance_valid(ghost):
		body.global_transform = ghost.global_transform
	else:
		body.global_position = _aim()
	placed.append(body)
	selected = body
	_clear_ghost()
	mode = "move"
	_status = "placed (%d/%d)" % [placed.size(), max_placed]
	if show_collision:
		_refresh_col(body)
	return _status


func cancel() -> String:
	_clear_ghost()
	mode = "idle"
	_status = "cancelled"
	return _status


func list_placed() -> String:
	_prune()
	var lines: PackedStringArray = PackedStringArray()
	lines.append("placed %d/%d" % [placed.size(), max_placed])
	for i in placed.size():
		var n: Node3D = placed[i]
		var mark := "*" if n == selected else " "
		lines.append("[%d]%s %s %s" % [i, mark, n.name, str(n.global_position)])
	return "\n".join(lines)


func select_i(i: int) -> String:
	_prune()
	if i < 0 or i >= placed.size():
		return "nope"
	selected = placed[i]
	mode = "move"
	if show_collision:
		_refresh_col(selected)
	return "sel %s" % selected.name


func delete_selected() -> String:
	if selected == null or not is_instance_valid(selected):
		return "nothing selected"
	var nm := selected.name
	placed.erase(selected)
	selected.queue_free()
	selected = null
	mode = "idle"
	_clear_col()
	return "deleted %s" % nm


func clear_all() -> String:
	_prune()
	for n in placed:
		if n != null and is_instance_valid(n):
			n.queue_free()
	placed.clear()
	selected = null
	_clear_ghost()
	mode = "idle"
	return "cleared"


func nudge(axis: String, amount: float) -> String:
	var target := _edit_target()
	if target == null:
		return "nothing to move"
	match axis:
		"x": target.global_position.x += amount
		"y": target.global_position.y += amount
		"z": target.global_position.z += amount
	if target == ghost:
		_aim_smooth = target.global_position
		_last_aim = target.global_position
	return str(target.global_position)


func move_to_aim() -> String:
	var target := _edit_target()
	if target == null:
		return "nothing to move"
	var aim := _aim()
	target.global_position = aim
	if target == ghost:
		_aim_smooth = aim
		_last_aim = aim
	return str(target.global_position)


func rotate_sel(axis: String, degrees: float) -> String:
	var target := _edit_target()
	if target == null:
		return "nothing to rotate"
	var r := deg_to_rad(degrees)
	match axis:
		"x": target.rotate_x(r)
		"y":
			target.rotate_y(r)
			if target == ghost:
				_ghost_yaw = target.rotation.y
		"z": target.rotate_z(r)
	return str(target.rotation_degrees)


func scale_by(factor: float) -> String:
	var target := _edit_target()
	if target == null:
		return "nothing to scale"
	target.scale *= Vector3(factor, factor, factor)
	return str(target.scale)


func set_scale_uniform(v: float) -> String:
	var target := _edit_target()
	if target == null:
		return "nothing to scale"
	target.scale = Vector3(v, v, v)
	return str(target.scale)


func snap_ground() -> String:
	if selected == null or not is_instance_valid(selected):
		return "select something"
	var space := _space()
	if space == null:
		return "no space"
	var from: Vector3 = selected.global_position + Vector3.UP * 2.0
	var to: Vector3 = selected.global_position + Vector3.DOWN * 50.0
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return "no ground"
	selected.global_position = hit.position
	return str(hit.position)


func save_maps(map_name: String = "default") -> String:
	_prune()
	map_name = map_name.strip_edges()
	if map_name == "":
		map_name = "default"
	var entries: Array = []
	for n in placed:
		if n == null or not is_instance_valid(n) or not (n is Node3D):
			continue
		var body := n as Node3D
		entries.append({
			"name": String(body.name),
			"source": str(body.get_meta("staging_source", "")),
			"model": str(body.get_meta("staging_model", "")),
			"position": [body.global_position.x, body.global_position.y, body.global_position.z],
			"rotation": [body.rotation.x, body.rotation.y, body.rotation.z],
			"scale": [body.scale.x, body.scale.y, body.scale.z],
		})
	DirAccess.make_dir_recursive_absolute(MAPS_DIR)
	var path := MAPS_DIR.path_join(map_name + ".json")
	var payload := {"staging_map": true, "version": 1, "name": map_name, "objects": entries}
	if not _write(path, JSON.stringify(payload, "\t")):
		return "write failed"
	_update_index(map_name, entries.size())
	_status = "saved %s (%d)" % [map_name, entries.size()]
	return "%s\n%s" % [_status, path]


func _update_index(map_name: String, count: int) -> void:
	var index_path := MAPS_DIR.path_join(MAPS_FILE)
	var index: Dictionary = {"maps": []}
	if FileAccess.file_exists(index_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(index_path))
		if typeof(parsed) == TYPE_DICTIONARY:
			index = parsed
	var maps: Array = index.get("maps", [])
	if typeof(maps) != TYPE_ARRAY:
		maps = []
	var found := false
	for i in maps.size():
		if typeof(maps[i]) == TYPE_DICTIONARY and str(maps[i].get("name", "")) == map_name:
			maps[i] = {"name": map_name, "objects": count, "updated": Time.get_datetime_string_from_system()}
			found = true
			break
	if not found:
		maps.append({"name": map_name, "objects": count, "updated": Time.get_datetime_string_from_system()})
	index["maps"] = maps
	_write(index_path, JSON.stringify(index, "\t"))


func load_map(map_name: String = "default") -> String:
	map_name = map_name.strip_edges()
	if map_name == "":
		map_name = "default"
	var path := MAPS_DIR.path_join(map_name + ".json")
	if not FileAccess.file_exists(path):
		return "missing %s" % path
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		return "bad json"
	var objects = data.get("objects", [])
	if typeof(objects) != TYPE_ARRAY:
		return "no objects"
	clear_all()
	var ok := 0
	var fail := 0
	for o in objects:
		if typeof(o) != TYPE_DICTIONARY:
			fail += 1
			continue
		if placed.size() >= max_placed:
			fail += 1
			continue
		var body: Node3D = null
		var model := str(o.get("model", "")).strip_edges()
		var src := str(o.get("source", "")).strip_edges()
		if model != "":
			body = _load_model_node(model)
		elif src != "":
			var n = host.get_tree().root.get_node_or_null(src)
			if n is Node3D:
				var d = n.duplicate()
				if d is Node3D:
					body = d
		if body == null:
			fail += 1
			continue
		body.name = "Staged_%d_map" % placed.size()
		if model != "":
			body.set_meta("staging_model", model)
		if src != "":
			body.set_meta("staging_source", src)
		var parent := _world_parent()
		if parent == null:
			body.queue_free()
			fail += 1
			continue
		parent.add_child(body)
		var pos = o.get("position", [0, 0, 0])
		var rot = o.get("rotation", [0, 0, 0])
		var scl = o.get("scale", [1, 1, 1])
		if typeof(pos) == TYPE_ARRAY and pos.size() >= 3:
			body.global_position = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
		if typeof(rot) == TYPE_ARRAY and rot.size() >= 3:
			body.rotation = Vector3(float(rot[0]), float(rot[1]), float(rot[2]))
		if typeof(scl) == TYPE_ARRAY and scl.size() >= 3:
			body.scale = Vector3(float(scl[0]), float(scl[1]), float(scl[2]))
		placed.append(body)
		ok += 1
	selected = placed.back() if placed.size() else null
	_status = "loaded %s (%d ok / %d skip)" % [map_name, ok, fail]
	return _status


func list_maps() -> String:
	DirAccess.make_dir_recursive_absolute(MAPS_DIR)
	var lines: PackedStringArray = PackedStringArray()
	lines.append("user://build_maps/")
	var index_path := MAPS_DIR.path_join(MAPS_FILE)
	if FileAccess.file_exists(index_path):
		lines.append(FileAccess.get_file_as_string(index_path))
	var da := DirAccess.open(MAPS_DIR)
	if da:
		da.list_dir_begin()
		var fn := da.get_next()
		while fn != "":
			if not da.current_is_dir() and fn.ends_with(".json"):
				lines.append(" • " + fn)
			fn = da.get_next()
		da.list_dir_end()
	return "\n".join(lines)


func _write(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


func _clear_col() -> void:
	for m in _col_meshes:
		if m != null and is_instance_valid(m):
			(m as Node).queue_free()
	_col_meshes.clear()


func _refresh_col(target: Node3D) -> void:
	_clear_col()
	if target == null or not is_instance_valid(target):
		return
	var parent := target.get_parent()
	if parent == null:
		parent = _world_parent()
	if parent == null:
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.95, 0.55, 0.15, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_walk_col(target, parent, mat)


func _walk_col(n: Node, parent: Node, mat: Material) -> void:
	if n is CollisionShape3D:
		var cs := n as CollisionShape3D
		if cs.shape != null and not cs.disabled:
			var mi := MeshInstance3D.new()
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.material_override = mat
			mi.mesh = _mesh_from_shape(cs.shape)
			parent.add_child(mi)
			mi.global_transform = cs.global_transform
			_col_meshes.append(mi)
	for c in n.get_children():
		_walk_col(c, parent, mat)


func _mesh_from_shape(shape: Shape3D) -> Mesh:
	if shape is BoxShape3D:
		var b := BoxMesh.new()
		b.size = (shape as BoxShape3D).size
		return b
	if shape is SphereShape3D:
		var s := SphereMesh.new()
		var r: float = (shape as SphereShape3D).radius
		s.radius = r
		s.height = r * 2.0
		return s
	if shape is CapsuleShape3D:
		var c := CapsuleMesh.new()
		var cap := shape as CapsuleShape3D
		c.radius = cap.radius
		c.height = cap.height
		return c
	if shape is CylinderShape3D:
		var cy := CylinderMesh.new()
		var cyl := shape as CylinderShape3D
		cy.top_radius = cyl.radius
		cy.bottom_radius = cyl.radius
		cy.height = cyl.height
		return cy
	var fb := BoxMesh.new()
	fb.size = Vector3(0.4, 0.4, 0.4)
	return fb


func _edit_target() -> Node3D:
	if mode == "place" and ghost != null and is_instance_valid(ghost):
		return ghost
	if selected != null and is_instance_valid(selected):
		return selected
	return null
