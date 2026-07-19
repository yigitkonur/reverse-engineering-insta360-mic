# safe offline reproduction

**evidence:** derived

**scope:** local inspection only

**last checked:** 2026-07-19

install the project in an isolated environment, then use files you obtained yourself.

```bash
python3 -m venv .venv
.venv/bin/pip install -e '.[test]'
.venv/bin/pytest -q
```

## inspect a local official package

```bash
insta360-mic-re inspect-firmware local-inputs/official-firmware-file
```

the command reports container metadata, checksums, hashes, and nested formats. it does not extract, patch, sign, install, or execute the package.

## decode synthetic captured bytes

```bash
insta360-mic-re decode-frame feef01091000000300010000
```

payload bytes are hidden by default. use the explicit privacy-sensitive flag only on data you are allowed to inspect.

## prepare local E-Ink files

```bash
insta360-mic-re prepare-wallpaper source.jpg panel.eink metadata.png
```

this creates a 24,960-byte panel file and 240 x 240 PNG locally. it does not connect to a microphone or make the plan executable.

## compare one setting offline

```bash
insta360-mic-re plan-setting tx_more '000000000000000000000000' vibration on
```

the result is a one-byte diff with no target identity, message ID, command frame, authorization state, or device transport.
