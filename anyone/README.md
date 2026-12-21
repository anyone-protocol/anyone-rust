# Anyone network

This fork builds Arti for the Anyone network instead of Tor. The network identity is compiled in,
so the client joins the Anyone network with no configuration.

## What differs from upstream

| File | Content |
| --- | --- |
| `crates/tor-dircommon/src/authority.rs` | The directory authorities: the v3 identities allowed to sign a consensus, and their directory addresses. |
| `crates/tor-dircommon/data/fallback_dirs.rs` | The fallback caches Arti downloads its first directory documents from. Generated. |
| `crates/tor-dirclient/src/request.rs` | The download size limit per microdescriptor and per router descriptor, raised from 8 KiB to 20 KiB. |

The Anon client ships an empty fallback list and bootstraps from the authorities, so the fallback
list here is the authorities themselves.

With only Anyone identities able to sign a consensus, a Tor consensus cannot validate, and the
client cannot fall back to the Tor network.

Relay families on the Anyone network are large, so their `family` lines make many descriptors
larger than 8 KiB. Upstream's limit truncates those downloads, and the client never learns about
the affected relays. The directory authorities reject any router descriptor over 20,000 bytes
(`MAX_DESCRIPTOR_UPLOAD_SIZE` in the Anon client), and a microdescriptor is smaller than the router
descriptor it comes from, so 20 KiB fits every descriptor the network accepts. If the authorities'
limit is raised, this limit has to be raised with it. A full batch of 500 digests is limited to
10 MiB.

### Drift guard

`anyone/check-drift.py` fails when a file differs from the latest upstream release tag (`arti-v*`)
in the history of `HEAD` without being listed in a table in this README, or when a commit that no
upstream release tag contains has no signature or a bad one. Files under `anyone/` and `.github/`,
the `Dockerfile`, and `.dockerignore` are this fork's own and need no listing. It reads the upstream
tags from `refs/upstream-tags/`, fetched from upstream, so a tag in this repository cannot stand in
for one. Every pull request runs it. To run it locally:

```
git fetch --no-tags https://gitlab.torproject.org/tpo/core/arti.git "+refs/tags/arti-v*:refs/upstream-tags/arti-v*"
anyone/check-drift.py
```

## Merging an upstream release

Upstream releases are merged into `main` from their release tags, through a pull request merged
with a merge commit, so upstream's history stays as it is. Merge release tags only, not upstream's
`main`: the drift guard accepts an unsigned commit only if an upstream release tag contains it.

1. Fetch the upstream tags and check the new tag's signature. Each release tag is signed by the
   Arti maintainer who made the release. If `git verify-tag` reports no public key, fetch the key
   it names with `gpg --keyserver hkps://keys.openpgp.org --recv-keys KEYID` and run it again.

   ```
   git fetch --no-tags https://gitlab.torproject.org/tpo/core/arti.git "+refs/tags/arti-v*:refs/upstream-tags/arti-v*"
   git verify-tag refs/upstream-tags/arti-vX.Y.Z
   ```

2. Merge the tag into a new branch from `main`, with a signed merge commit:

   ```
   git fetch origin
   git switch -c upstream-arti-vX.Y.Z origin/main
   git merge -S --no-ff -m "Merge upstream arti-vX.Y.Z" refs/upstream-tags/arti-vX.Y.Z
   ```

3. Resolve any conflicts. They come up in the files listed in the tables in this README, where
   upstream changed lines this fork also changes. Apply this fork's change to upstream's new
   version of the file. For `fallback_dirs.rs`, keep this fork's file with
   `git checkout --ours crates/tor-dircommon/data/fallback_dirs.rs`, and regenerate it as in
   [Regenerating the network identity](#regenerating-the-network-identity) if upstream changed its
   format. Finish with `git commit -S`.

4. Check what upstream changed in its own `debian/` since the previous release, and carry over
   what applies to `anyone/debian/`, such as changes to the service's hardening:

   ```
   git diff refs/upstream-tags/arti-vPREVIOUS refs/upstream-tags/arti-vX.Y.Z -- debian/
   ```

5. If upstream raised `rust-version` in `crates/arti/Cargo.toml`, set the new version as
   `RUST_VERSION` in the `Dockerfile` and in `.github/workflows/debian-packages.yml`, and in the
   image of that workflow's `test` job.

6. Run the drift guard and the tests. The drift guard now compares against the new tag. If
   upstream moved a file this fork changes, it fails until the table lists the new path.

   ```
   anyone/check-drift.py
   cargo test --locked -p arti -p arti-client -p tor-config-path -p tor-dirclient -p tor-dircommon
   ```

7. Push the branch and open a pull request. Its run builds and install-tests every package and
   bootstraps each one on the live network. The repository ruleset `require-verified-commits`,
   which requires signed commits, does not apply to branches named `upstream-arti-v*`, so the
   push of upstream's unsigned commits goes through. Merging them into `main` takes an account on
   the ruleset's bypass list, which can bypass it only by merging a pull request. Merge with
   **Create a merge commit**, never squash or rebase, which would rewrite upstream's history. The
   branch can be deleted after the merge.

8. Release from `main` as in [Builds and releases](#builds-and-releases):
   `vX.Y.Z-anyone-vA.B-beta`, then `vX.Y.Z-anyone-vA.B`. Keep the previous `A.B` unless this
   fork's own changes are different.

## Regenerating the network identity

The authority list compiled into the Anon client, `src/app/config/auth_dirs.inc` in
[ator-protocol](https://github.com/anyone-protocol/ator-protocol), is the source of truth.

```
anyone/build-network-config.py <path to auth_dirs.inc> [--toml FILE] [--evidence DIR]
```

The script:

1. reads the authority list from `auth_dirs.inc`
2. fetches each authority's ed25519 identity, which `auth_dirs.inc` does not carry, and checks it
   three ways: the authority's own descriptor, the current consensus, and its microdescriptor
   served by two other authorities
3. checks that `authority.rs` lists the same identities and addresses in the same order
4. writes `fallback_dirs.rs` only if every check passes

`authority.rs` is edited by hand and checked by the script. No signature is verified by the
script. Arti verifies the consensus signatures at bootstrap, and a wrong fallback identity fails
closed because the channel handshake to that relay is rejected.

`--toml` also writes the identity as an Arti config file, for running an unmodified upstream Arti
against the Anyone network. `--evidence` keeps the fetched documents and a JSON summary.

Arti warns on an unrecognized config key and carries on with its defaults, so a misspelled key in
such a file leaves Tor's authorities in place. Check the log for `unrecognized configuration key`.

## Terms and conditions

Arti runs no command until the user has agreed to the Anyone terms and conditions at
https://anyone.io/terms, the same rule the Anon client applies. `--help` and `--version` work
without agreement. Agreement is any one of:

- `application.agree_to_terms = true` in the config, or `-o application.agree_to_terms=true`
- `arti proxy --agree-to-terms`, which also records the agreement in the state directory
- a `terms-agreement` file in the state directory from an earlier agreement
- answering `y` at the prompt, which is shown when standard input is a terminal

Without any of these and without a terminal, Arti exits with an error.

The `terms-agreement` file counts only if it contains exactly `agreed`, with no trailing newline,
and passes Arti's file permission checks. Arti logs a warning when it ignores the file. To agree
without the prompt, use the config option rather than writing the file.

The check runs before every command, so a command added upstream is covered with no change here.
The default build has only `proxy`. Upstream's tests for the optional `hss`, `hsc` and `keys`
commands do not agree to the terms, so they fail when those features are enabled.

| File | Content |
| --- | --- |
| `crates/arti/src/terms.rs` | The check, the prompt, and the agreement file. |
| `crates/arti/src/lib.rs` | The `--agree-to-terms` flag on `proxy`, and the check before any command runs. |
| `crates/arti/src/cfg.rs` | The `application.agree_to_terms` option. |
| `crates/arti/src/arti-example-config.toml` | The option in the example config. |
| `crates/arti-client/src/config.rs` | A public accessor for the state directory. |
| `crates/arti/tests/testcases/arti/terms-not-agreed.*` | A test that `arti proxy` refuses to start without agreement. |

## Branding

What the program prints carries the Anyone name, as the Anon client's output does. The source keeps
upstream's wording: `crates/arti/src/branding.rs` replaces the words on their way out, so messages
added or reworded upstream are covered with no change here.

It replaces the words `Tor` with `Anyone`, `tor` with `anyone`, `a Tor` with `an Anyone`, and
`Arti`, and `arti` as the program name, with `anyone-rust`. A word that is part of a longer name is
kept, such as `Tor-Family-Preference`, `tor_dirmgr`, `arti-client`, a path like
`/usr/local/bin/arti`, or `C Tor`.

It applies to:

- log lines, including those printed before the config is loaded, which also leave out the crate
  each message comes from, as the Anon client's do. Log filters still use crate names, such as
  `tor_dirmgr=debug`.
- help text, `--version`, and command-line errors, which are printed without color
- the error printed when the program exits on a failure

The replacement covers everything printed, including names that are data: a hostname such as
`tor.example.com` is shown as `anyone.example.com`, and a relay nicknamed `Tor` as `Anyone`. A
word right after `/` or `.` is kept, so paths are shown as they are.

Outside the output, the default folders are named `anyone-rust`, such as `~/.config/anyone-rust`
on Linux, and so are the config files, `anyone-rust.toml` and `anyone-rust.d/`. Crate names,
identifiers, the cargo binary name `arti`, protocol messages on the wire, documentation, and
copyright notices stay as upstream.

| File | Content |
| --- | --- |
| `crates/arti/src/branding.rs` | The replacement, the log writer, and the two exit paths. |
| `crates/arti/src/lib.rs` | The early log writer and the exit paths go through `branding.rs`. |
| `crates/arti/src/logging.rs` | The console and file log writers go through `branding.rs`, without crate names. |
| `crates/tor-config-path/src/arti_client_paths.rs` | The default folder name. |
| `crates/arti-client/src/config.rs` | The default config file names. |
| `crates/arti/tests/testcases/arti/help.stdout` | The expected `--help` output. |
| `crates/arti/tests/testcases/arti/rebranded-early-log.*` | A test that a log line printed before the config is loaded is rebranded and has no crate name. |

## Debian package

`.github/workflows/debian-packages.yml` builds the `anyone-rust` package for Debian bookworm and
trixie and Ubuntu jammy, noble, and resolute, on amd64 and arm64. The packaging is in
`anyone/debian/`. Upstream's `debian/` is left as it is, and the build replaces it with
`anyone/debian/` before running `dpkg-buildpackage`. Each suite gets its own build, because the
binary links the suite's OpenSSL and SQLite.

The package installs:

- the program as `/usr/bin/anyone-rust`
- `/etc/anyone-rust/anyone-rust.toml`, which only puts the state and cache under
  `/var/lib/anyone-rust`
- the folder `/etc/anyone-rust/anyone-rust.d/` for your own settings, in `.toml` files that are
  read after the main file and that upgrades never change
- upstream's example config, listing every setting, as
  `/usr/share/doc/anyone-rust/examples/arti-example-config.toml`
- the `anyone-rust` systemd service, which runs as the `anyone-rust` user and listens for SOCKS on
  `127.0.0.1:9150` and `[::1]:9150`

As the Anon package does, the install asks whether the user accepts the terms at
https://anyone.io/terms, and stops without installing anything unless they do. The service agrees
through its command line, `-o application.agree_to_terms=true`, as the Anon service does through its
defaults file. For an unattended install, give the answer first:

```
echo "anyone-rust anyone-rust/terms boolean true" | debconf-set-selections
```

Purging the package removes `/var/lib/anyone-rust` and the answer. The `anyone-rust` system user
stays, as is usual for Debian packages.

### Builds and releases

Every pull request runs the drift guard, the tests of the crates this fork changes, the ten package
builds, and an install test of each package in a fresh container of its suite. The install test
checks that the package refuses to install without agreement and installs with it, that the
service's command bootstraps on the live network and serves SOCKS, that its output never names Tor
or Arti, and that purging cleans up.

A tag builds the packages for release after the same jobs pass:

- `vX.Y.Z-anyone-vA.B-beta` builds version `X.Y.Z+anyoneA.B~beta-1~SUITE+1` for `anon-beta-SUITE`
- `vX.Y.Z-anyone-vA.B` builds version `X.Y.Z+anyoneA.B-1~SUITE+1` for `anon-live-SUITE`

`X.Y.Z` must match the version of the `arti` crate. `A.B` is the version of this fork's own
changes and carries over from one upstream release to the next: a fix raises `B`, and a larger
change raises `A` and resets `B` to `0`. `SUITE` is `d12.bookworm`, `d13.trixie`, `jammy`,
`noble`, or `resolute`, the suffixes the Anon package uses, and the distributions are the Anon
client's own, so users add the Anyone apt repository as for the Anon client and run
`apt install anyone-rust`. A beta version sorts below the live version with the same `A.B`. A
change after a beta takes the next `A.B`, starting again with a beta.

Releasing has two steps, and neither uses a GitHub secret.

1. The workflow creates a GitHub release for the tag, only if the tag's commit is on `main`. The
   release has the ten packages and `anyone-rust-TAG-packages.tar`, which holds each package with
   its `.changes` and `.buildinfo` files under their real names. GitHub replaces the `~` in release
   file names, so the publish job reads the archive, not the separate files.
2. The Nomad job in `anyone/anyone-rust-publish.hcl` publishes a release to the apt repository.
   Register it once, then dispatch it with the tag, from the job's page in the Nomad UI or with:

   ```
   nomad job dispatch -namespace live-services -meta tag=v2.8.0-anyone-v1.0-beta anyone-rust-publish
   ```

The job downloads the archive and checks that every upload is for the tag's channel. It uploads
them to the apt repository's incoming queue over SSH and processes the queue, the same way the Anon
client's releases are published. Then it checks that every suite in the repository lists the new
version, and it fails if one does not.

The job reads its SSH key from Vault at `kv/live-services/anyone-rust-publish`, in the field
`ssh_key`, as a base64-encoded private key. The matching public key must be one of the apt
repository's authorized upload keys. The job finds the repository through the Consul service
`anon-debian-repo-reprepro`. It requests the repository's `deb-repo` host volume without mounting
it, so it only runs on the host that already holds the repository's signing key.

The apt repository processes each suite's upload on its own, so a failed publish can leave some
suites with the new version and others without it. Dispatching the job again is safe: suites that
already have the version are skipped.

The job uses the host's network, because it connects to the repository's published port on the
same host. When it fails, its exit code, shown in the allocation's events, says where:

| Exit code | Step |
| --- | --- |
| 10 | The tag is not a release tag |
| 11 | The repository's Consul service is not registered |
| 12 | Installing the job's tools failed |
| 13 | Downloading the release archive failed |
| 14 | The archive does not hold the ten uploads for the tag's channel |
| 15 | The repository's SSH server did not answer |
| 16 | The upload was refused, for example because the key is not authorized |
| 17 | Processing the repository's incoming queue failed |
| 18 | A suite does not list the new version |

## Container image

`.github/workflows/build-and-publish-image.yml` builds the `Dockerfile` on every push to `main`
and publishes `ghcr.io/anyone-protocol/anyone-rust:main` and `:<commit sha>`.

- `anyone-rust proxy` runs as the `anyone-rust` user, uid 10001, with SOCKS on `0.0.0.0:9150`.
- `XDG_CONFIG_HOME=/etc` makes `/etc/anyone-rust/anyone-rust.toml` and
  `/etc/anyone-rust/anyone-rust.d/` the default config, so it applies under any command, not only
  the default one.
- `/etc/anyone-rust/anyone-rust.toml` holds container settings only. Extra settings go in files
  mounted under `/etc/anyone-rust/anyone-rust.d/`.
- State and cache live on the `/var/lib/anyone-rust` volume.
- The image stops with SIGINT. The program has no handler for SIGTERM, and as process 1 in the
  container it ignores it, so a stop with SIGTERM would wait for the timeout and then kill it.
- The image does not agree to the terms and conditions for the user. Run it as
  `proxy --agree-to-terms`, set the option in a mounted config file, or run it with `-it` to
  answer the prompt. With `-t` but not `-i` (in Compose, `tty: true` without
  `stdin_open: true`), it waits at the prompt indefinitely.

The build context is an allowlist in `.dockerignore`. The workspace has members under `examples/`
and `maint/`, and cargo will not load it without them, so those directories are copied along with
`crates/`.

### Upgrading from an earlier image

Images built before the rename used `arti` names: the `/var/lib/arti` volume and config under
`/etc/arti/`. The current image does not read them, and does not warn about them.

- Mount the existing volume at `/var/lib/anyone-rust` to keep the state, including the chosen
  guards and any recorded agreement to the terms. The uid is unchanged, so the files stay readable.
  A fresh volume starts with empty state and picks new guards.
- Move extra config from `/etc/arti/arti.d/` to `/etc/anyone-rust/anyone-rust.d/`. Config left at
  the old path is ignored, so settings such as bridges stop applying.

A local build likewise uses `~/.config/anyone-rust`, `~/.local/share/anyone-rust`, and
`~/.cache/anyone-rust` on Linux, and ignores the earlier `arti` folders.
