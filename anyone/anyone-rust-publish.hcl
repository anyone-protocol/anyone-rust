job "anyone-rust-publish" {
  datacenters = ["ator-fin"]
  type        = "batch"
  namespace   = "live-services"

  constraint {
    attribute = "${meta.pool}"
    value     = "live-services"
  }

  parameterized {
    meta_required = ["tag"]
  }

  reschedule {
    attempts = 0
  }

  group "anyone-rust-publish" {
    volume "deb-repo" {
      type      = "host"
      source    = "deb-repo"
      read_only = true
    }

    restart {
      attempts = 0
      mode     = "fail"
    }

    task "anyone-rust-publish-task" {
      driver = "docker"

      config {
        image   = "docker.io/library/debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e"
        command = "/bin/bash"
        args    = ["/local/publish.sh"]
      }

      resources {
        cpu    = 256
        memory = 256
      }

      vault {
        role = "any1-nomad-workloads-controller"
      }

      identity {
        name = "vault_default"
        aud  = ["any1-infra"]
        ttl  = "1h"
      }

      consul {}

      template {
        data        = <<-EOH
        {{ with secret "kv/live-services/anyone-rust-publish" }}{{ base64Decode .Data.data.ssh_key }}{{ end }}
        EOH
        destination = "secrets/id_ed25519"
        perms       = "0600"
      }

      template {
        data        = <<-EOH
        {{- range service "anon-debian-repo-reprepro" }}
        REPO_HOST={{ .Address }}
        REPO_PORT={{ .Port }}
        {{- end }}
        EOH
        destination = "local/repo.env"
        env         = true
      }

      template {
        data        = <<-EOH
        #!/bin/bash
        set -euo pipefail

        tag="$NOMAD_META_tag"
        if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-anyone-v[1-9][0-9]*\.(0|[1-9][0-9]*)(-beta)?$ ]]; then
          echo "Tag $tag is not vX.Y.Z-anyone-vA.B or vX.Y.Z-anyone-vA.B-beta." >&2
          exit 1
        fi
        case "$tag" in
          *-beta*) channel=beta ;;
          *) channel=live ;;
        esac

        if ! printenv REPO_HOST > /dev/null; then
          echo "The Consul service anon-debian-repo-reprepro is not registered." >&2
          exit 1
        fi

        apt-get update -qq
        apt-get install -y -qq --no-install-recommends ca-certificates curl dput openssh-client > /dev/null

        cd /local
        mkdir pkg
        curl -fsSL "https://github.com/anyone-protocol/anyone-rust/releases/download/$tag/anyone-rust-$tag-packages.tar" | tar -x -C pkg

        count=$(find pkg -name '*.changes' | wc -l)
        if [ "$count" -ne 10 ]; then
          echo "The release has $count uploads, not 10." >&2
          exit 1
        fi
        for changes in pkg/*.changes; do
          dist=$(sed -n 's/^Distribution: //p' "$changes")
          case "$dist" in
            anon-$channel-*) ;;
            *) echo "$changes is for $dist, not anon-$channel." >&2; exit 1 ;;
          esac
        done

        mkdir -p /root/.ssh
        ssh-keyscan -p "$REPO_PORT" "$REPO_HOST" > /root/.ssh/known_hosts 2> /dev/null
        printf '%s\n' 'Host repo' "  HostName $REPO_HOST" "  Port $REPO_PORT" '  User reprepro' \
          '  IdentityFile /secrets/id_ed25519' '  IdentitiesOnly yes' '  StrictHostKeyChecking yes' \
          > /root/.ssh/config
        printf '%s\n' '[repo]' 'fqdn = repo' 'login = reprepro' 'method = scp' \
          'incoming = /data/debian/incoming' 'allow_unsigned_uploads = 1' > dput.cf

        dput -c dput.cf repo pkg/*.changes
        status=0
        ssh repo "reprepro processincoming incoming" || status=1

        for changes in pkg/*.changes; do
          dist=$(sed -n 's/^Distribution: //p' "$changes")
          version=$(sed -n 's/^Version: //p' "$changes")
          arch=$(sed -n 's/^Architecture: //p' "$changes")
          if curl -fsSL "https://deb.en.anyone.tech/dists/$dist/main/binary-$arch/Packages" |
            awk -v v="$version" 'BEGIN { RS = "" } /^Package: anyone-rust\n/ && index($0, "\nVersion: " v "\n") { found = 1 } END { exit !found }'; then
            echo "$dist $arch has anyone-rust $version"
          else
            echo "$dist $arch does not have anyone-rust $version" >&2
            status=1
          fi
        done
        exit "$status"
        EOH
        destination = "local/publish.sh"
        perms       = "0755"
      }
    }
  }
}
