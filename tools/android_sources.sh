# android_sources.sh -- for the scripts that build Android libraries in a container (tools/*-android). Source it. /w is the docker volume
# dessert-swsr, where everything is kept for the next time.

# get_ndk r30 -> /w/android-ndk-r30
get_ndk() {
  [ -d "/w/android-ndk-$1" ] && return
  case $1 in          # Google's list has SHA-1 sums
    r27c) sum=090e8083a715fdb1a3e402d0763c388abb03fb4e;;
    r30) sum=5107f898313790e449e87eee2183d9a20602dee9;;
    *) echo "get_ndk: no checksum for $1" >&2; return 1;;
  esac
  curl -fsSL --retry 5 -o /w/ndk.zip "https://dl.google.com/android/repository/android-ndk-$1-linux.zip"
  echo "$sum  /w/ndk.zip" | sha1sum -c - && unzip -q /w/ndk.zip -d /w && rm /w/ndk.zip
}

# get_git FOLDER URL COMMIT-OR-TAG [SUBFOLDER...]: exactly that version, unchanged; only the subfolders if there are any
get_git() {
  folder=$1 url=$2 version=$3; shift 3
  if [ ! -d "$folder/.git" ]; then
    rm -rf "$folder"; git init -q "$folder"
    [ $# = 0 ] || git -C "$folder" sparse-checkout set "$@"
  fi
  if [ "$(cat "$folder/.git/dessert-version" 2> /dev/null)" != "$version" ]; then
    git -C "$folder" fetch -q --depth 1 --filter=blob:none "$url" "$version"
    git -C "$folder" config remote.origin.url "$url"; git -C "$folder" config remote.origin.promisor true
    git -C "$folder" -c advice.detachedHead=false checkout -q -f FETCH_HEAD
    echo "$version" > "$folder/.git/dessert-version"
  fi
  git -C "$folder" checkout -q -f . && git -C "$folder" clean -fdxq
}

# Android's header files that the NDK does not have; the compiler finds them by itself afterwards
get_android_headers() {
  a=/w/android-headers
  get_git $a/libhardware https://android.googlesource.com/platform/hardware/libhardware 7e08958a6cbe2b02c9d80a66fba68fd8a864d73d include include_all
  get_git $a/core https://android.googlesource.com/platform/system/core a3b721a32242006b59cb12bd62c9133632af3a2d \
    libcutils/include liblog/include libsync/include libsystem/include libutils/include libvndksupport/include
  get_git $a/native https://android.googlesource.com/platform/frameworks/native 4f463a6b1de9198963dc6aff74154a504ba3f8f6 \
    libs/arect/include libs/nativewindow/include vulkan/include
  C_INCLUDE_PATH=$(find $a -type d \( -name include -o -name include_all \) -prune | sort | tr '\n' ':')
  export C_INCLUDE_PATH=${C_INCLUDE_PATH%:}
  export CPLUS_INCLUDE_PATH=$C_INCLUDE_PATH
}

# quietly NAME COMMAND...: the output goes to /w/NAME.log, and its end is shown if the command fails
quietly() {
  log=/w/$1.log; shift
  "$@" > "$log" 2>&1 || { tail -50 "$log" >&2; echo "failed: $1 ... (all of it: $log)" >&2; return 1; }
}
