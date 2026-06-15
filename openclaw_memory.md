# MEMORY.md

## Factory Reset Persistence

This OpenClaw installation is designed for a factory-reset device.

`~/.openclaw` belongs to the rootfs factory image and may be reset during factory restore.

Persistent user-owned data must be stored under:

```text
/data/openclaw-persist
```

Inside OpenClaw, the same location is available as:

```text
~/.openclaw/persistent-data
```

When a task creates files that the user expects to keep after factory reset, place those files in `/data/openclaw-persist` or a clearly named subdirectory of it.

Examples:

- User exports
- Long-term memories
- Project artifacts the user asks to preserve
- Uploaded or generated user content
- Device-specific user settings

Do not store durable user data only under `~/.openclaw`, because that directory is intentionally restored to the initialized factory version.
