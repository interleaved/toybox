;; Channel news for the interleaved-guix channel.
;; Each entry names a commit in the public channel history.  Guix shows an
;; entry when its commit is new to the pulling client.  The dedicated news flow
;; (ci/mirror-news.sh) publishes this file and checks every commit hash against
;; the public history before it pushes.  See ticket 09 and docs/adr/0011.
(channel-news
  (version 0)

  (entry (commit "120d016f3394a4fa4dd3a4c6c67397595c6b21e5")
    (title (en "A service applies your romhacks for you"))
    (body (en "A Guix Home service now applies your romhacks with no manual step.
Add home-romhack-build-service-type to your home configuration, set a SOURCE
directory of your ROMs and a TARGET directory for the results, and the service
patches every ROM it can on a timer and once at login. It reads ROMs inside zip
files too, so you can leave a download zipped. The service runs as your user,
under the guix you pulled, so run guix pull first. See the romhack-build manual
for the fields and the setup.")))

  (entry (commit "652b06456e8c0fb8874145620f96e3b3c400ce9d")
    (title (en "Romhacks join the channel"))
    (body (en "Curated ROM hacks are now in the channel. Each ships only its BPS
patches and a metadata record, never a ROM, so you apply a patch to a ROM you
already own. The flips package in the channel applies them. Run guix pull, then
guix search romhack to list the hacks, then guix install the one you want. More
to come.")))

  (entry (commit "45b8828c3ba3f3a7a1005a4ab718ab30f3d378d3")
    (title (en "Flips joins the channel"))
    (body (en "The flips package is now in the channel. Flips (Floating IPS)
creates and applies IPS and BPS patches, the format romhacks ship. The channel
builds it from source in two variants: flips is the command-line program, and
flips-gtk adds the GTK graphical program. Both install the same flips command, so
you pick one. It builds for x86_64. Run guix pull, then guix install flips, and
start it with the flips command.")))

  (entry (commit "9c45498d78152ecd2cedbdbcb185e2a046ea9cdf")
    (title (en "Mango joins the channel"))
    (body (en "The mango package is now in the channel. Mango is a self-hosted
manga reader that runs Mihon extensions. The channel installs the upstream prebuilt
server binary, run through the Guix loader, and it builds for x86_64 and aarch64. It
ships the extension host jars and an OpenJDK runtime, so extensions run with no extra
setup. Run guix pull, then guix install mango, and start it with the mango command.")))

  (entry (commit "87fb00b6c0a17e42a83519fe739bcb70e47120fb")
    (title (en "VictoriaLogs joins the channel"))
    (body (en "The victoria-logs package is now in the channel. VictoriaLogs is a
log database with an embedded query UI. The channel installs the upstream prebuilt
static binary, which runs on Guix System with no patching. It builds for x86_64 and
aarch64. The vmutils and vlutils packages ship alongside it, for the vmauth gate and
the command-line tools. Run guix pull, then guix install victoria-logs, and start it
with the victoria-logs command.")))

  (entry (commit "17864ba930c8ba382df65c3318b78eba4ac23048")
    (title (en "Datalevin joins the channel"))
    (body (en "The datalevin package is now in the channel. Datalevin is a simple
durable Datalog database. The channel ships every version from 1.0.0, each from
the upstream prebuilt artifacts, so you select one with datalevin@VERSION and a
plain datalevin resolves to the newest. The dtlv command runs the native binary
for a fast command and the jar for the server. Run guix pull, then
guix install datalevin, and start it with the dtlv command.")))

  (entry (commit "8d254798cf4fa1ba897391f0398aaa1b4ac19e07")
    (title (en "AdGuard Home joins the channel"))
    (body (en "The adguard-home package is now in the channel. AdGuard Home is a
network-wide DNS server that blocks ads and trackers. The channel installs the
upstream prebuilt static binary, which runs on Guix System with no patching. It
builds for x86_64 and aarch64. Run guix pull, then guix install adguard-home, and
start it with the adguard-home command.")))

  (entry (commit "0dbecf770a649fe021d662d2c4304172b4d662c1")
    (title (en "Claude Code joins the channel"))
    (body (en "The claude-code package is now in the channel. Claude Code is
Anthropic's command line coding tool. It is proprietary, so the channel ships no
prebuilt binary for it, and guix builds it on your own machine from Anthropic's
release. Run guix pull, then guix install claude-code, and start it with the
claude command.")))

  (entry (commit "ddc77bfa383da91a72d34e036038d3c4265ac696")
    (title (en "The engram memory server joins the channel"))
    (body (en "The engram package is now in the channel. engram is a
self-hosted memory server for Claude, which stores facts on a box you own. It
runs on the JVM from a vendored dependency lock. Run guix pull, then
guix install engram, and start it with the engram command.")))

  (entry (commit "41ea39c7e98476263ce81588b7a819d57a12d5fb")
    (title (en "The GitHub Actions runner joins the channel"))
    (body (en "The github-runner package is now in the channel. It installs
the GitHub Actions self-hosted runner, patched to run natively on Guix System
with no FHS container. Run guix pull, then guix install github-runner. See
'man github-runner-config' and 'info github-runner' to set it up.")))

  (entry (commit "680c8a6b57e9ca95bbe3b45606231fb9c2a1e7cd")
    (title (en "Two Nerd Fonts join the channel"))
    (body (en "Victor Mono Nerd Font and Hack Nerd Font are now in the
channel. Run guix pull, then guix install, to get either one. Both carry
the full Nerd Font glyph set.")))

  (entry (commit "0302c7e0a60bf352398f94a4c632939fdfb3e4a9")
    (title (en "The build report is live"))
    (body (en "A public build report is now online at
https://status.interleaved.io/. It shows each day's pipeline run and the
pass or fail result of every package."))))
