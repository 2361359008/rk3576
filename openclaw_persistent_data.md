# Persistent Data Policy

This OpenClaw workspace is part of the factory rootfs image.

Factory reset restores `/home/user/.openclaw` to this initialized clean state.
Do not store long-term user data only inside this workspace unless it is safe to reset.

Use this directory for data that must survive factory reset:

```text
/data/openclaw-persist
```

The same location is also available inside the OpenClaw state directory as:

```text
~/.openclaw/persistent-data
```

When creating files that represent user-owned durable data, memories, exports, project artifacts, uploaded content, or anything the user explicitly asks to preserve, write them under `/data/openclaw-persist` or a subdirectory of it.

Temporary files, generated caches, logs, sessions, and replaceable OpenClaw internal state may remain under `~/.openclaw` and will be reset by factory restore.
