@tool
extends EditorPlugin

# Adds the Guild autoload and a settings resource at res://guild_settings.tres.

const SETTINGS_PATH := "res://guild_settings.tres"


func _enable_plugin() -> void:
	add_autoload_singleton("Guild", "res://addons/guild/guild.gd")
	if not FileAccess.file_exists(SETTINGS_PATH):
		var s := GuildSettings.new()
		ResourceSaver.save(s, SETTINGS_PATH)
		print("Guild: created %s. Set the endpoint, project ID and public keys from the console." % SETTINGS_PATH)


func _disable_plugin() -> void:
	remove_autoload_singleton("Guild")
