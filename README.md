# @dryad/data-postgres

A PostgreSQL provider for Dryad's [`@std/data`](https://github.com/dryadlang/docs/blob/main/stdlib/data.md).
It is written in pure Dryad: the wire protocol, SCRAM-SHA-256 authentication
(SHA-256, HMAC and PBKDF2 included) and the value encoding all run on `@std/net`,
with no native library.

```dryad
import { PgDriver } from "@dryad/data-postgres";     // importing it registers "postgres"
import { Data_Open, Data_Execute, Data_Query } from "@std/data";

let opened = Data_Open("postgres://app@localhost:5432/shop");
if (opened[1] != null) {
    print(opened[1]);
}
let db = opened[0];
Data_Execute(db, "INSERT INTO products (name, price) VALUES (?, ?)", ["pen", 1.5]);
let rows = Data_Query(db, "SELECT name, price FROM products WHERE price < ?", [10.0]);
db.dispose();
```

Run scripts that open connections with `dryad --allow-net` (or `DRYAD_ALLOW_NET=1`).

Requires a Dryad build whose stdlib includes `@std/data`
([dryadlang/source#31](https://github.com/dryadlang/source/pull/31)) and TLS
certificate verification ([dryadlang/source#32](https://github.com/dryadlang/source/pull/32)).

## Connection URL

```text
postgres://user[:password]@host[:port]/database[?option=value&...]
```

| Part | Default | Notes |
|------|---------|-------|
| `user` | required | Percent-encode special characters (`%40` for `@`) |
| `password` | `PGPASSWORD` | When the URL has no password, the `PGPASSWORD` environment variable is used, as libpq does. Prefer it to putting passwords in URLs |
| `host` | `localhost` | |
| `port` | `5432` | |
| `database` | the user name | |
| `sslmode` | `disable` | See [TLS](#tls) |
| `sslrootcert` | system CAs | PEM file with the CA certificates that `verify-ca` / `verify-full` trust |
| `application_name` | `dryad` | Shown in `pg_stat_activity` |

## TLS

`sslmode` has libpq's meanings:

| `sslmode` | Encrypted | Server certificate checked | Protects against |
|-----------|-----------|----------------------------|------------------|
| `disable` | no | no | nothing |
| `require` | yes | no | passive eavesdropping only |
| `verify-ca` | yes | issued by a trusted CA | eavesdropping, and servers without a certificate from your CA |
| `verify-full` | yes | issued by a trusted CA and names the host | eavesdropping and impersonation (recommended) |

Trusted CAs are the system's, or the ones in `sslrootcert` (for a private CA or a
cloud provider's CA bundle):

```text
postgres://app@db.internal/shop?sslmode=verify-full&sslrootcert=/etc/ssl/db-ca.pem
```

A certificate problem fails the connection with the reason, for example
`TLS handshake with PostgreSQL failed: TLS handshake failed: certificate verify
failed: hostname mismatch`. Unlike libpq, `require` never verifies the certificate,
even when a root certificate file exists. Use `verify-ca` or `verify-full` for that.

## Authentication

| Server method | Supported |
|---------------|-----------|
| `scram-sha-256` (the default since PostgreSQL 14) | yes |
| `password` (cleartext) | yes; use only with `sslmode=verify-full` |
| `trust` | yes |
| `md5` | no (deprecated by PostgreSQL); the error says so |

The server also proves it knows the password (the SCRAM server signature is
checked).

SCRAM derives a key with PBKDF2 at the server's iteration count (4096 by
default). In Dryad's interpreter that takes about 6 seconds, once per process for
each password and salt: the derived keys are cached in memory, so later
connections only compute the two signatures (about 15 ms per connection). To make the first connection faster on a development
server, lower `scram_iterations` (PostgreSQL 16+) before setting the password.

## Values

| PostgreSQL | Dryad |
|------------|-------|
| `smallint`, `integer`, `bigint`, `oid` | integer |
| `real`, `double precision` | float, exact (sent and received in binary) |
| `boolean` | boolean |
| `numeric` | string (exact decimal text) |
| `text`, `varchar`, `char` | string |
| `date`, `timestamp`, `timestamptz`, `interval` | string, in PostgreSQL's output format (ISO 8601 by default) |
| `json`, `jsonb`, `uuid`, arrays, others | string (their text form) |
| `NULL` | `null` |

Parameters: integers are sent as `bigint`, floats as `double precision`, booleans as
`boolean`. Strings and `null` are sent untyped, so the server takes the type from
the context (`WHERE created > ?` with `"2026-01-01"` works). Add a cast when there
is no context: `SELECT ?::int`.

## Placeholders

Write `?` as with any `@std/data` provider. It becomes `$1`, `$2`... Placeholders
inside strings (`'...'`, `E'...'`, `$$...$$`), quoted names and comments are left
alone. SQL that already uses `$1`-style placeholders is sent as written. Use that
style when the SQL needs the jsonb operators `?`, `?|` and `?&`.

## Behaviour

- Each statement is prepared and described before it runs, so `execute()` refuses
  a statement that returns rows and `query()` one that does not, without running it.
  One statement per call.
- Results are read in full before `query()` returns (an `ArrayRowCursor`).
- Server errors come back as `"message: detail (SQLSTATE code)"`, for example
  `relation "x" does not exist (SQLSTATE 42P01)`.
- After a statement fails inside a transaction, PostgreSQL ignores further statements
  until the end of the transaction. `commit()` then returns
  `The transaction was rolled back because a statement in it failed`.
- `dispose()` rolls back an open transaction, sends Terminate and closes the
  socket. The session also exposes `status` (`I`, `T` or `E`, from the last
  ReadyForQuery) and `parameters` (what the server reported, e.g.
  `server_version`).

## Development

```sh
docker run -d --name pg -e POSTGRES_USER=dryad -e POSTGRES_PASSWORD="$PGPASSWORD" \
    -e POSTGRES_DB=dryad_test -p 127.0.0.1:55432:5432 postgres:17-alpine

DRYAD=/path/to/dryad scripts/test.sh                       # unit tests (no server)
PGTEST_URL=postgres://dryad@127.0.0.1:55432/dryad_test \
DRYAD=/path/to/dryad scripts/test.sh                       # + server tests
```

`tests/ssl_test.dryad` also runs when `PGTEST_SSL_URL` (a server with `ssl=on`,
reached as `localhost`) and `PGTEST_SSL_ROOTCERT` (the CA that issued its
certificate) are set. The certificate must name `localhost` but not `127.0.0.1`.
See `.github/workflows/ci.yml` for how CI generates one.

`tests/unit_test.dryad` checks the crypto against published vectors (SHA-256
from FIPS 180-4, SCRAM from RFC 7677) and against Python's `hashlib`/`hmac` (HMAC,
PBKDF2), plus float encoding, placeholder rewriting, URL parsing, sslmode mapping and
protocol framing, the authenticator's steps and message encoding. `tests/server_test.dryad` runs `DataConformance_Run`
and checks types, parameters, transactions, errors and connection failures against
a real server. `tests/ssl_test.dryad` checks each `sslmode` against a server with
SSL on. CI runs all of them against PostgreSQL 14 and 17.

`scripts/bench.sh --micro` times the hot paths without a server (placeholder
rewriting, parameter encoding, message building, row decoding);
`scripts/bench.sh` with `PGTEST_URL` set times connections, queries, inserts
and reading 20000 rows against a real server.

| Module | Contents |
|--------|----------|
| `src/postgres.dryad` | `PgDriver`; registers it |
| `src/session.dryad` | `PgSession`, `PgTransaction`: statements and transactions, a reply-handler table |
| `src/connection.dryad` | `PgConnection`: TCP, TLS, startup, request/reply exchanges |
| `src/target.dryad` | URL parsing |
| `src/sql.dryad` | `?` to `$n` |
| `src/protocol/wire.dryad` | Message framing over the stream |
| `src/protocol/messages.dryad` | Builders and readers for each protocol message |
| `src/protocol/types.dryad` | Value mapping: encoder table by Dryad kind, decoder table by type OID |
| `src/protocol/float.dryad` | IEEE 754 float4/float8 encoding |
| `src/auth/authenticator.dryad` | Answers authentication requests: one step function per method |
| `src/auth/scram.dryad` | SCRAM-SHA-256 client |
| `src/crypto/` | SHA-256, HMAC-SHA-256, PBKDF2, base64 |

## License

MIT
