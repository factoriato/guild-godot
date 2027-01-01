class_name GuildSettings
extends Resource

## Guild settings for this project (res://guild_settings.tres). No secrets:
## public keys only identify the game and environment. Never put a server key here.

## Your Guild server, e.g. https://guild.example.com
@export var endpoint := "http://localhost:8700"
## Project ID from the console, e.g. sc-7c2e91
@export var project_id := ""
## development or production
@export_enum("development", "production") var environment := "development"
## Public key for Development (pk_dev_…)
@export var development_public_key := ""
## Public key for Production (pk_live_…)
@export var production_public_key := ""
## Hold analytics until Guild.lantern.set_consent(true)
@export var require_consent := false
## Report script errors as Lantern error reports
@export var capture_errors := true
## Sign in anonymously and refresh Remote Config on startup
@export var auto_sign_in := true


func public_key() -> String:
	return production_public_key if environment == "production" else development_public_key
