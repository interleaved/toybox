# VictoriaLogs

The VictoriaLogs service runs a self-hosted log database on your Guix System
host. It stores logs and serves a query UI. This is a system service, so you add
it to your system configuration. By default it runs on the loopback interface
with no gate, so only users on the host reach it.

## Before you start

Add the channel and run `guix pull` first. That gives your system the service
module.

## Add the service

Add the service to your `operating-system` configuration, then reconfigure.

```scheme
(use-modules (interleaved services victoria-logs))

(operating-system
  ;; ...
  (services
   (cons (service victoria-logs-service-type)
         %base-services)))
```

Apply the configuration.

```
sudo guix system reconfigure /etc/config.scm
```

The default service binds `127.0.0.1:9428`, stores data under
`/var/lib/victoria-logs`, keeps logs for 30 days, and runs as the `victoria-logs`
user. It runs no gate, so any user on the host reads and writes it, and nothing
off the host reaches it.

## The configuration fields

Pass a `victoria-logs-configuration` record to set the fields.

```scheme
(service victoria-logs-service-type
         (victoria-logs-configuration
          (retention "90d")
          (data-directory "/srv/victoria-logs")))
```

- `data-directory`: where the logs are stored. The default is
  `/var/lib/victoria-logs`.
- `retention`: how long logs stay. The default is `30d`.
- `listen-address`: the address VictoriaLogs listens on. The default is
  `127.0.0.1:9428`.
- `basic-auth-username`: the username for the built-in Basic Auth gate. The gate
  is off until you set it.
- `basic-auth-password-file`: a path to a file on the host that holds the
  password.
- `extra-options`: a list of extra VictoriaLogs flags, for anything the fields
  above do not cover, such as a syslog listener.
- `user` and `group`: the account the process runs under. The default is
  `victoria-logs`.
- `vmauth`: a `vmauth-configuration` record that turns on the vmauth gate. The
  gate is off until you set it.

## Send and read logs

Send one log line over HTTP.

```
curl -X POST http://127.0.0.1:9428/insert/jsonline \
  -H 'Content-Type: application/json' \
  --data-binary '{"_msg":"hello","_time":"2026-12-29T00:00:00Z"}'
```

Read it back with a query.

```
curl http://127.0.0.1:9428/select/logsql/query --data-urlencode 'query=hello'
```

Open the query UI in a browser at `http://127.0.0.1:9428/select/vmui/`.

## Gate the logs for several readers

The default gate is off, so the database is open to local users only. To let
several people read with separate credentials, or to reach the logs from another
host, turn on the vmauth gate. vmauth sits in front of the database and holds the
credentials.

Keep VictoriaLogs on the loopback address, and set the `vmauth` field with a path
to a vmauth configuration file on the host.

```scheme
(service victoria-logs-service-type
         (victoria-logs-configuration
          (listen-address "127.0.0.1:9428")
          (vmauth (vmauth-configuration
                   (auth-config "/etc/vmauth.yml")
                   (listen-address ":8427")))))
```

vmauth then listens on port 8427 and forwards to VictoriaLogs. Write the
credentials and the routes in `/etc/vmauth.yml`. See the vmauth docs for the file
format.

## Keep credentials off the store

A credential never goes in your system configuration. The built-in Basic Auth
reads its password from the file at `basic-auth-password-file`. vmauth reads its
credentials from the file at `auth-config`. Both files live on the host, so the
password never enters the world-readable store.

## Keep passwords out of the vmauth config

The vmauth configuration file holds one password per user. You can keep the
password out of that file too. Write an environment reference in place of it.
Supply the value from a separate host file.

In the vmauth configuration file, write `%{NAME}` in place of each password.

```yaml
users:
  - username: "alice"
    password: "%{VMAUTH_ALICE}"
    url_map:
      - src_paths: ["/select/.*"]
        url_prefix: "http://127.0.0.1:9428/"
```

Set the `environment-file` field to a host file of `KEY=VALUE` lines. The service
reads that file at start and adds the lines to the vmauth environment. vmauth then
expands each `%{NAME}` from that environment.

```scheme
(vmauth-configuration
 (auth-config "/etc/victoria-logs/vmauth.yml")
 (environment-file "/etc/victoria-logs/vmauth.env"))
```

```
# /etc/victoria-logs/vmauth.env  (chmod 640, root:vmauth)
VMAUTH_ALICE=...
VMAUTH_CI_INGEST=...
```

The password now lives only in the environment file. You can hand that file to a
secrets tool that writes it at system activation, so no cleartext sits in your
repository. At shepherd configuration load, the service reads the file. So a changed password
needs a reconfigure or a shepherd reload.

vmauth also offers client-certificate auth (mTLS), which stores no password at
all. That feature needs the enterprise vmauth build, so it is not available in
this channel's open-source build.
