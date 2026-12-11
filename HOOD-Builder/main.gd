extends Node
# entry for the loader - just spins up the host

const CORE := "staging_core.gd"
var _core: Node


func _mod_init(_hood, manifest: Dictionary) -> void:
	_boot()
	print("[Builder] up %s" % str(manifest.get("version", "?")))


func _ready() -> void:
	if _core == null:
		_boot()


func _boot() -> void:
	if _core != null and is_instance_valid(_core):
		return
	var base := (get_script() as Script).resource_path.get_base_dir()
	var path := base.path_join(CORE)
	var scr = load(path)
	if scr == null or not scr.can_instantiate():
		push_error("[Builder] core failed to load")
		return
	_core = scr.new()
	_core.name = "BuilderCore"
	add_child(_core)
