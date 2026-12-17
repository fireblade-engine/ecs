#!/usr/bin/env bash
# Linux probe (Ubuntu 24.04 noble or 22.04 jammy, x86_64 or aarch64, Swift 6.4.x). Same steps as the Windows probe.
# Needs git, python3, openssl, tar. Lines marked REPORT are the results.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
P=/tmp/prebuilt-probe; rm -rf $P; mkdir -p $P/consumer/Sources/App; cd $P
swiftc -print-target-info | grep -E 'compilerVersion|swiftCompilerTag'           # REPORT
. /etc/os-release; echo "$ID $VERSION_CODENAME $(uname -m)"                          # REPORT
TAG=$(swiftc -print-target-info | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("swiftCompilerTag") or "")')
case "$ID-$VERSION_CODENAME-$(uname -m)" in
  ubuntu-noble-x86_64) PLAT=ubuntu_noble_x86_64;; ubuntu-noble-aarch64) PLAT=ubuntu_noble_aarch64;;
  ubuntu-jammy-x86_64) PLAT=ubuntu_jammy_x86_64;; ubuntu-jammy-aarch64) PLAT=ubuntu_jammy_aarch64;;
  *) echo "unsupported distro for SwiftPM prebuilts: SwiftPM returns no host platform -> always source"; exit 1;;
esac
NAME=$TAG-$PLAT; echo "manifest name: $NAME"                                         # REPORT
curl -sL -o /dev/null -w "%{http_code}\n" https://download.swift.org/prebuilts/swift-syntax/604.0.0/$NAME.json  # REPORT
cat > consumer/Package.swift <<'EOF'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Consumer",
    dependencies: [.package(url: "https://github.com/fireblade-engine/ecs.git", from: "2.0.0")],
    targets: [.executableTarget(name: "App", dependencies: [.product(name: "FirebladeECSMacros", package: "ecs")])]
)
EOF
printf 'import FirebladeECS\nimport FirebladeECSMacros\n@Component struct Position { var x: Double = 0 }\nprint(Position().x)\n' > consumer/Sources/App/main.swift
( cd consumer && swift package resolve && grep -A4 swift-syntax Package.resolved | grep version && ls -R .build/prebuilts || true )  # REPORT

# Build the SwiftPM-format prebuilt for this exact toolchain
git clone -q --depth 1 --branch 604.0.0 https://github.com/swiftlang/swift-syntax.git ss
T='"SwiftBasicFormat","SwiftCompilerPlugin","SwiftCompilerPluginMessageHandling","SwiftDiagnostics","SwiftIDEUtils","SwiftIfConfig","SwiftLexicalLookup","SwiftLibraryPluginProvider","SwiftOperators","SwiftParser","SwiftParserDiagnostics","SwiftRefactor","SwiftSyntax","SwiftSyntax509","SwiftSyntax510","SwiftSyntax600","SwiftSyntax601","SwiftSyntax602","SwiftSyntax603","SwiftSyntax604","SwiftSyntaxBuilder","SwiftSyntaxMacroExpansion","SwiftSyntaxMacros","SwiftSyntaxMacrosGenericTestSupport","SwiftSyntaxMacrosTestSupport","SwiftWarningControl","_SwiftLibraryPluginProviderCShims","_SwiftSyntaxCShims","_SwiftSyntaxGenericTestSupport"'
printf '\npackage.products += [.library(name: "MacroSupport", type: .static, targets: [%s])]\n' "$T" >> ss/Package.swift
( cd ss && time swift build -c release -debug-info-format none --product MacroSupport --build-system native )   # REPORT time
BIN=$(cd ss && swift build -c release --build-system native --show-bin-path)
mkdir -p stage/lib stage/Modules mirror/swift-syntax/604.0.0
cp $BIN/libMacroSupport.a stage/lib/; find $BIN -maxdepth 2 -name '*.swiftmodule' -type f -exec cp {} stage/Modules/ \;
ls stage/Modules | wc -l                                                              # REPORT (~29)
tar -C stage -czf mirror/swift-syntax/604.0.0/$NAME-MacroSupport.tar.gz lib Modules   # Linux uses .tar.gz
mkdir certs; cd certs
printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > leaf.ext
openssl req -x509 -newkey rsa:2048 -nodes -keyout root.key -out root.pem -days 3650 -subj "/CN=Local Prebuilts Root/O=Local" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj "/CN=Local Prebuilts Signer/O=Local/OU=LOCAL/UID=LOCAL"
openssl x509 -req -in leaf.csr -CA root.pem -CAkey root.key -CAcreateserial -out leaf.pem -days 825 -extfile leaf.ext
openssl x509 -in root.pem -outform der -out root.cer; openssl x509 -in leaf.pem -outform der -out leaf.cer; cd ..
python3 -I "$HERE/sign_manifest.py" mirror/swift-syntax/604.0.0/$NAME-MacroSupport.tar.gz mirror/swift-syntax/604.0.0/$NAME.json \
  certs/leaf.key certs/leaf.cer certs/root.cer \
  SwiftBasicFormat,SwiftCompilerPlugin,SwiftDiagnostics,SwiftIDEUtils,SwiftIfConfig,SwiftWarningControl,SwiftLexicalLookup,SwiftOperators,SwiftParser,SwiftParserDiagnostics,SwiftRefactor,SwiftSyntax,SwiftSyntaxBuilder,SwiftSyntaxMacros,SwiftSyntaxMacroExpansion,SwiftSyntaxMacrosTestSupport,SwiftSyntaxMacrosGenericTestSupport,_SwiftCompilerPluginMessageHandling,_SwiftLibraryPluginProvider \
  Sources/_SwiftSyntaxCShims/include,Sources/_SwiftLibraryPluginProviderCShims/include
cd consumer; rm -rf .build
F="--cache-path $P/cache --experimental-prebuilts-download-url file://$P/mirror --experimental-prebuilts-root-cert $P/certs/root.cer"
swift package resolve $F; ls .build/prebuilts/swift-syntax/604.0.0                     # REPORT
time swift build -v $F > build.log 2>&1 || tail -20 build.log                         # REPORT time
{ grep -o -- '-module-name Swift[A-Za-z0-9_]*' build.log || true; } | sort -u; echo "swift-syntax modules compiled: $(grep -c -- '-module-name Swift' build.log || true)"                       # REPORT (expect nothing)
swift run $F App                                                                       # REPORT (expect 0.0)
rm -rf .build; time swift build -v --disable-experimental-prebuilts > base.log 2>&1; echo "baseline swift-syntax modules compiled: $({ grep -o -- '-module-name Swift[A-Za-z0-9_]*' base.log || true; } | sort -u | wc -l)"        # REPORT baseline time
