# SPDX-License-Identifier: MIT
{ pkgs, buildMesonProject }:
let
  src = ./fixtures/native-ffi;
  lockFile =
    if pkgs.stdenv.hostPlatform.isDarwin then
      ./fixtures/native-ffi/darwin.lock.json
    else
      ./fixtures/native-ffi/linux.lock.json;
  built = buildMesonProject {
    inherit src lockFile;
    pname = "ffi";
    version = "1";
    buildInputs = [ pkgs.zlib ];
  };
  ffi = built.packages.proof.projections;
in
assert built.fetches == [ ];
pkgs.runCommand "meson-native-foreign-consumers"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.jdk
    ];
  }
  ''
    PYTHONPATH=${ffi.python-ffi} python - <<'PY'
    import ctypes, json, pathlib, purifier_native
    answer = purifier_native.load("proof").answer
    answer.argtypes = []
    answer.restype = ctypes.c_int
    assert answer() == 42
    value = json.load(open('${ffi.native.catalog}'))
    assert value["includeDirectories"] and value["pkgConfigDirectories"]
    pathlib.Path("library-path").write_text(value["libraries"]["proof"])
    PY
    cat > Foreign.java <<'JAVA'
    import java.lang.foreign.*;
    import java.nio.file.Path;

    public class Foreign {
      public static void main(String[] args) throws Throwable {
        System.loadLibrary("proof");
        try (var arena = Arena.ofConfined()) {
          var explicit = SymbolLookup.libraryLookup(Path.of(args[0]), arena).find("answer").orElseThrow();
          var loaded = SymbolLookup.loaderLookup().find("answer").orElseThrow();
          if (loaded.address() != explicit.address()) {
            throw new AssertionError("JVM library path resolved a different native symbol");
          }
          var call = Linker.nativeLinker().downcallHandle(explicit, FunctionDescriptor.of(ValueLayout.JAVA_INT));
          if ((int) call.invokeExact() != 42) throw new AssertionError("native answer");
        }
      }
    }
    JAVA
    javac --enable-preview --release ${pkgs.lib.versions.major pkgs.jdk.version} Foreign.java
    java @${ffi.java-ffi}/java.args --enable-preview --enable-native-access=ALL-UNNAMED Foreign "$(cat library-path)"
    printf '{"pythonAnswer":42,"javaAnswer":42}\n' > "$out"
  ''
