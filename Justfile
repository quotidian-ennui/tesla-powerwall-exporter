set positional-arguments
set unstable
set script-interpreter := ['/usr/bin/env', 'bash', '-eo', 'pipefail']

LOCAL_DOCKER_CONTAINER := "powerwall-export"
DOCKER_PUBLIC_IMAGE_LATEST := "ghcr.io/quotidian-ennui/tesla-powerwall-exporter:latest"
DOCKERFILE_UBER := justfile_directory() / "src/main/docker/Dockerfile.jvm-uber"
DOCKERFILE_NATIVE := justfile_directory() / "src/main/docker/Dockerfile.native-micro"
DOCKER_IMAGE_TAG := `whoami` / LOCAL_DOCKER_CONTAINER + ":latest"
GRADLE_NATIVE_OPTS := "-Dquarkus.package.jar.enabled=false -Dquarkus.native.enabled=true -Dquarkus.native.container-build=true -Dquarkus.native.container-runtime=docker"
GRADLE_UBER_OPTS := "-Dquarkus.package.jar.enabled=true -Dquarkus.package.jar.type=uber-jar"
GRADLE_ENABLE_SPOTLESS := "-PdisableSpotlessJava=false -PdisableSpotlessGradle=false"
QUARKUS_APP_PROPERTIES := justfile_directory() / "src/main/resources/application.properties"

# Set this to be --no-problems-report for 8.12+

GRADLE_OPTS := env("GRADLE_OPTS", "--no-problems-report")

[doc('show recipes')]
[private]
@help:
    just --list --list-prefix "  "

[doc('Show proposed release notes')]
[group("release")]
@changelog *args='--unreleased':
    git cliff "$@" 2>/dev/null

[doc('Use Docker to build/run')]
[group("docker")]
[script]
docker action="help": check_tesla_env
    #
    # shellcheck disable=SC2068
    # shellcheck disable=SC1083

    action="{{ action }}"
    docker_args=()
    docker_args+=("-p 9961:9961")
    docker_args+=("-e QUARKUS_HTTP_PORT=9961")
    docker_args+=("-e TESLA_ADDR=$TESLA_ADDR")
    docker_args+=("-e TESLA_BACKUP_ADDR=${TESLA_BACKUP_ADDR:-$TESLA_ADDR}")
    docker_args+=("-e TESLA_EMAIL=$TESLA_EMAIL")
    docker_args+=("-e TESLA_PASSWORD=$TESLA_PASSWORD")
    docker_args+=("-e LOG_LEVEL=DEBUG")
    if [[ "$#" -ne "0" ]]; then shift; fi
    case "$action" in
      uber)
        just build uber
        docker build --pull -t "{{ DOCKER_IMAGE_TAG }}" -f "{{ DOCKERFILE_UBER }}" .
        ;;
      build|native)
        # pull the image because we're building a docker image.
        just build native pull
        docker build --pull -t  "{{ DOCKER_IMAGE_TAG }}" -f "{{ DOCKERFILE_NATIVE }}" .
        ;;
      latest)
        just check_tesla_env
        docker pull "{{ DOCKER_PUBLIC_IMAGE_LATEST }}"
        docker run --rm -it --name "{{ LOCAL_DOCKER_CONTAINER }}" \
            ${docker_args[@]} \
            "{{ DOCKER_PUBLIC_IMAGE_LATEST }}"
        ;;
      latest-native)
        just check_tesla_env
        docker pull "{{ DOCKER_PUBLIC_IMAGE_LATEST }}-native"
        docker run --rm -it --name "{{ LOCAL_DOCKER_CONTAINER }}" \
            ${docker_args[@]} \
            "{{ DOCKER_PUBLIC_IMAGE_LATEST }}-native"
        ;;
      run|start)
        just check_tesla_env
        docker run --rm -it --name "{{ LOCAL_DOCKER_CONTAINER }}" \
            ${docker_args[@]} \
            "{{ DOCKER_IMAGE_TAG }}"
        ;;
      *)
        echo "Unknown action: $action"
        echo ""
        echo "just docker uber | native to build a container using uber-jar or quarkus native"
        echo "just docker run | start to start a previously built container"
        echo "just docker latest to run the public latest image"
        echo "just docker latest-native to run the public latest native image"
        echo ""
        exit 0
        ;;
    esac

# only native is useful, others here for completeness

[doc('Publish a snapshot image to ghcr.io')]
[group("docker")]
[script]
publish type="native": clean
    #
    # shellcheck disable=SC1083

    _giturl_to_base () {
      local url=$1
      url=${url%%.git}
      url=${url#*github.com:}
      url=${url#*github.com/}
      echo "$url"
    }

    type="{{ type }}"
    gitRemote=$(git remote get-url origin 2>/dev/null | grep "github.com") || true
    imageName="ghcr.io/$(_giturl_to_base "$gitRemote")"
    imageTag="$(git rev-parse --short HEAD)-$type"
    if [[ "$#" -ne "0" ]]; then shift; fi
    case "$type" in
      uber)
        ./gradlew {{ GRADLE_OPTS }} build {{ GRADLE_UBER_OPTS }}
        docker build --pull -t "$imageName:$imageTag" -f "{{ DOCKERFILE_UBER }}" .
        ;;
      native)
        ./gradlew {{ GRADLE_OPTS }} build {{ GRADLE_NATIVE_OPTS }}
        docker build --pull -t  "$imageName:$imageTag" -f "{{ DOCKERFILE_NATIVE }}" .
        ;;
      *)
        echo "Unknown type: $type"
        echo ""
        echo "Publish a docker image to ghcr.io using the current git ref"
        echo ""
        echo "just publish uber | native"
        exit 0
        ;;
    esac
    docker push "$imageName:$imageTag"

[doc('Tag & release')]
[group("release")]
[script]
please-release push="github":
    #
    # shellcheck disable=SC1083

    check_uptodate() {
      local default_branch=$(git remote show "origin" | grep 'HEAD branch' | cut -d' ' -f5)
      local remote_hash=$(git ls-remote origin "refs/heads/$default_branch" | cut -f1)
      local_hash=$(git rev-parse "$(git branch --show-current)")
      if [[ "$remote_hash" != "$local_hash" ]]; then
        echo "⚠️ Remote hash differs, are we up to date?"
        exit 1
      fi
    }

    check_tag_is_new() {
      local tag="$1"
      if [[ -n "$(git tag -l "$tag")" ]]; then
        echo "⚠️ Tag already exists; aport"
        return 1
      fi
      return 0
    }

    tag=$(just next)
    echo "Release: $tag"
    if check_tag_is_new "$tag"; then
      git diff --quiet || (echo "⚠️ git is dirty" && exit 1)
      check_uptodate
      push="{{ push }}"
      git tag -a "$tag" -m "release: $tag"
      case "$push" in
        push|github|gh)
          git push --tags
          ;;
        *)
          ;;
      esac
    fi

alias release := please-release

[doc('Print the current calculated version')]
[group("release")]
[script]
version:
    # shellcheck disable=SC1083
    lastTag="$(git describe --tags --abbrev=0)"
    tagCommit="$(git rev-parse --short "$lastTag")"
    currentCommit="$(git rev-parse --short HEAD)"
    if [[ "$currentCommit" != "$tagCommit" ]]; then
      bumped="$(git cliff --bumped-version --unreleased 2>/dev/null)"
      echo "$bumped-SNAPSHOT"
    else
      echo "$lastTag"
    fi

[doc('Print the next calculated version')]
[group("release")]
[script]
next:
    #
    version="$(git cliff --bumped-version --unreleased 2>/dev/null || true)"
    echo "${version#"${version%%[0-9]*}"}"

[doc('Cleanup')]
[group("build")]
@clean:
    rm -rf node_modules build bin
    -docker images --format json | jq -c '{ image: .Repository, tag: .Tag, id: .ID }' | grep -e "<none>" -e "{{ LOCAL_DOCKER_CONTAINER }}" | jq -r '.id' | xargs -r docker rmi
    -docker image prune -f

[doc('Do a build perhaps in the style of jar|uber|native')]
[group("build")]
[script]
build style="native" pull_policy="missing":
    #
    # shellcheck disable=SC1083
    set -eo pipefail

    readonly style="{{ style }}"
    readonly quarkusProperties="{{ QUARKUS_APP_PROPERTIES }}"
    pull_policy="{{ pull_policy }}"
    buildVersion="$(just version)"
    case "$pull_policy" in
    pull)
      image=$(cat "$quarkusProperties" | grep "quarkus.native.builder-image=" | cut -f 2 -d'=')
      docker pull "$image"
      pull_policy="missing"
      ;;
    *)
      ;;
    esac

    case "$style" in
      jar)
        ./gradlew -PbuildVersion="$buildVersion" {{ GRADLE_OPTS }} build
        ;;
      uber)
        ./gradlew -PbuildVersion="$buildVersion" {{ GRADLE_OPTS }} build {{ GRADLE_UBER_OPTS }}
        ;;
      native)
        ./gradlew -PbuildVersion="$buildVersion" {{ GRADLE_OPTS }} build {{ GRADLE_NATIVE_OPTS }} -Dquarkus.native.builder-image.pull="$pull_policy"
        ;;
      *)
        echo -e "Unknown build style: $style\n"
        echo -e "just build jar    : builds a jar using default configuration"
        echo -e "just build uber   : builds an uber-jar"
        echo -e "just build native : build a native executable with the corresponding image policy"
        echo -e "                    native allows (pull|always|missing|never) as the pull_policy\n"
        ;;
    esac

[doc('./gradlew spotlessApply')]
[group("build")]
@fmt:
    ./gradlew {{ GRADLE_OPTS }} --quiet {{ GRADLE_ENABLE_SPOTLESS }} spotlessApply
    just --fmt --unstable

[doc('./gradlew check (with spotlessApply)')]
[group("build")]
@check:
    ./gradlew {{ GRADLE_OPTS }}  {{ GRADLE_ENABLE_SPOTLESS }} spotlessApply check

[doc('./gradlew test')]
[group("build")]
@test:
    ./gradlew {{ GRADLE_OPTS }} test

[doc('./gradlew quarkusDev')]
[group("build")]
@dev: check_tesla_env
    ./gradlew {{ GRADLE_OPTS }} -Dorg.gradle.console=plain quarkusDev

[doc('./gradlew quarkusRun')]
[group("build")]
@run: check_tesla_env
    ./gradlew {{ GRADLE_OPTS }} -Dorg.gradle.daemon=false -Dorg.gradle.console=plain quarkusRun

[doc('Generate and append vulnerability dismissals for tesla-powerwall-exporter')]
[group("housekeeping")]
[script]
suppress-vulns:
    #
    # shellcheck disable=SC1083
    set -eo pipefail

    tmp_file=$(mktemp)
    trap 'rm -f "$tmp_file"' EXIT
    today="$(date "+%Y-%m-%d")"
    gh my vulns -j \
      | grep -F 'tesla-powerwall-exporter' \
      | today="$today" yq ea -p=json -o=yaml '
        . as $item ireduce ({};
          .[($item.CVE // $item.GHSA)].packages += [$item.package] |
          .[($item.CVE // $item.GHSA)].reason = "tolerable_risk" |
          .[($item.CVE // $item.GHSA)].comment = "This is a tolerable risk" |
          .[($item.CVE // $item.GHSA)].commentary = "autogenerated via just suppress-vulns " + strenv(today)
        )
      ' - \
      | yq -o=yaml 'with_entries(.value.packages |= unique)' > "$tmp_file"

    yq ea -i '
      select(fileIndex == 0) *+ select(fileIndex == 1) |
      with_entries(.value.packages |= unique)
    ' .github/dismiss-alerts.yml "$tmp_file"

[no-cd]
[no-exit-message]
[private]
[script]
check_tesla_env:
    #
    set -eo pipefail
    if [[ -z "$TESLA_ADDR" ]]; then echo "TESLA_ADDR not defined; abort"; exit 1; fi
    if [[ -z "$TESLA_EMAIL" ]]; then echo "TESLA_EMAIL not defined; abort"; exit 1; fi
    if [[ -z "$TESLA_PASSWORD" ]]; then echo "TESLA_PASSWORD not defined; abort"; exit 1; fi
