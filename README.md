# Guild for Godot

The Godot addon for [Guild](https://factoriato.com/guild/):
- **Squire**: players, storage, Remote Config, Leaderboards, Co-op Sessions;
- **Lantern**: analytics and error reports;
- **Crossroads**: experiments and rollouts.

It talks to a Guild server you host yourself.

- Godot 4.3 or later, GDScript. MIT licence.
- Install: copy `addons/guild` into your project, then enable **Guild** in **Project › Project Settings › Plugins**. This adds the `Guild` autoload and creates `res://guild_settings.tres`.

## Set up

Open `res://guild_settings.tres` and fill in the endpoint, project ID, environment and the public keys from the console (**Deployment › API keys**). Public keys only identify the game; **never put a server key in a build**.

## Use

```gdscript
var r := await Guild.squire.auth.sign_in_anonymously()      # or sign_in_with_device()
await Guild.squire.storage.save("save.slot1", {"level": 3})
var save := await Guild.squire.storage.load("save.slot1")   # save.value is null if missing
var chaos = Guild.squire.remote_config.get_value("cabin_chaos_level", 3)
await Guild.squire.leaderboards.submit("distance", 1200)
var lobby := await Guild.squire.coop.create_lobby(4)         # lobby.value["code"] == "K7QX2M"
Guild.lantern.track("level_complete", {"level": 3})
var variant := Guild.crossroads.get_variant("cabin_chaos_v2")
```

Every call returns a `GuildResult`: check `ok`, then read `value`, or `code` and `message` on failure.

With settings present, the addon does three things on startup:
1. It signs in anonymously.
2. It starts a Lantern session.
3. It refreshes Remote Config.

`Guild.started` fires when done.

Events are queued offline in `user://guild/`, batched, gzipped and retried with backoff. Script errors become error reports (Godot 4.5+). For multiplayer, `GuildRelayPeer` is a `MultiplayerPeer` over the Guild relay.

The full guide, with every call next to its Unity equivalent, is in [guild-server's docs/sdk/README.md](https://github.com/factoriato/guild-server/blob/main/docs/sdk/README.md).

## Sample and tests

- `sample/` is a scene that exercises every call, including a 2-player co-op test.
- Tests run headless:

  ```sh
  godot --headless --path . --import
  godot --headless --path . --script res://tests/run_tests.gd
  ```
