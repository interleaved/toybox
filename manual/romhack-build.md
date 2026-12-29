# Romhack build

The romhack build tool applies ROM patches to ROMs you own. The channel ships
curated romhacks. Each romhack is a set of BPS patches, and each patch names the
ROM it expects by a checksum. The tool reads your ROMs, matches each patch to its
ROM, and writes the patched ROM to an output directory. It ships no ROM, so you
supply your own.

## Before you start

Run `guix pull` first. That gives you the channel, so the tool can find the
romhacks.

## Run it once

Run the tool with a source directory and a target directory.

```
guix romhack-build SOURCE TARGET
```

SOURCE is the directory of your ROMs. TARGET is where the patched ROMs go. Here is
an example.

```
guix romhack-build ~/roms ~/.local/share/romhacks
```

The tool scans SOURCE and applies every romhack it can. It writes each patched ROM
to TARGET. A rerun with no change does nothing. To force a full rescan, add
`--rescan`.

## Zipped ROMs

SOURCE can hold a ROM inside a zip file. The tool reads each zip, finds the ROM
entries, and patches a matching entry with no manual unzip. A ROM from a database
often arrives this way, so you can leave the zip in place.

## Run it automatically

The home service runs the tool for you, on a timer and once at login. Add it to
your Guix Home configuration.

```
(use-modules (interleaved home services romhack-build))

(service home-romhack-build-service-type
         (home-romhack-build-configuration
          (source "/home/you/roms")))
```

The configuration has three fields.

- `source`: the ROM directory. This field is required.
- `target`: where the patched ROMs go. The default is `$XDG_DATA_HOME/romhacks`.
- `schedule`: an mcron time specification. The default is every minute.

The service runs as you, under the guix you pulled. It never runs at reconfigure.

## Where the patched ROMs land

The tool writes each patched ROM into TARGET, named by the romhack. Point your
emulator at TARGET.

## Keep the channel pulled

The tool applies the romhacks you pulled. Run `guix pull` now and then, so you get
new romhacks and new versions.
