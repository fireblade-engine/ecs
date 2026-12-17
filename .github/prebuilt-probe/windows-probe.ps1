# Windows probe: why swift-syntax builds from source, and whether a self-hosted SwiftPM prebuilt fixes it.
# Run in PowerShell on the Windows host with the Swift 6.4.3 toolchain. No repo changes. Needs git, python3, openssl
# (Git for Windows ships openssl.exe in C:\Program Files\Git\usr\bin). Lines marked REPORT are the results.
$ErrorActionPreference = "Stop"
$Here = $PSScriptRoot
$P = "C:\prebuilt-probe"; Remove-Item -Recurse -Force $P -ErrorAction SilentlyContinue; New-Item -ItemType Directory $P | Out-Null
Set-Location $P

# --- Part A: diagnose (5 min) ---
swiftc -print-target-info | Select-String "compilerVersion|swiftCompilerTag"            # REPORT
New-Item -ItemType Directory consumer\Sources\App -Force | Out-Null
@'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Consumer",
    dependencies: [.package(url: "https://github.com/fireblade-engine/ecs.git", from: "2.0.0")],
    targets: [.executableTarget(name: "App", dependencies: [.product(name: "FirebladeECSMacros", package: "ecs")])]
)
'@ | Set-Content consumer\Package.swift
@'
import FirebladeECS
import FirebladeECSMacros
@Component struct Position { var x: Double = 0 }
print(Position().x)
'@ | Set-Content consumer\Sources\App\main.swift
Set-Location consumer
swift package resolve
Get-Content Package.resolved | Select-String -Context 0,4 "swift-syntax"                 # REPORT (resolved version)
Get-ChildItem -Recurse .build\prebuilts -ErrorAction SilentlyContinue | Select-Object FullName  # REPORT (empty dir = no manifest)
$tag = "swift-6.4.3-RELEASE"   # replace with swiftCompilerTag printed above if different
curl.exe -sL -o NUL -w "%{http_code}`n" "https://download.swift.org/prebuilts/swift-syntax/604.0.0/$tag-windows_x86_64.json"   # REPORT (expect 404)
curl.exe -sL -o NUL -w "%{http_code}`n" "https://download.swift.org/prebuilts/swift-syntax/604.0.0/swift-6.4.1-RELEASE-windows_x86_64.json"  # REPORT (expect 200)
Set-Location $P

# --- Part B: build a SwiftPM-format prebuilt of swift-syntax for this exact toolchain (~12 min) ---
git clone -q --depth 1 --branch 604.0.0 https://github.com/swiftlang/swift-syntax.git ss
$targets = '"SwiftBasicFormat","SwiftCompilerPlugin","SwiftCompilerPluginMessageHandling","SwiftDiagnostics","SwiftIDEUtils","SwiftIfConfig","SwiftLexicalLookup","SwiftLibraryPluginProvider","SwiftOperators","SwiftParser","SwiftParserDiagnostics","SwiftRefactor","SwiftSyntax","SwiftSyntax509","SwiftSyntax510","SwiftSyntax600","SwiftSyntax601","SwiftSyntax602","SwiftSyntax603","SwiftSyntax604","SwiftSyntaxBuilder","SwiftSyntaxMacroExpansion","SwiftSyntaxMacros","SwiftSyntaxMacrosGenericTestSupport","SwiftSyntaxMacrosTestSupport","SwiftWarningControl","_SwiftLibraryPluginProviderCShims","_SwiftSyntaxCShims","_SwiftSyntaxGenericTestSupport"'
Add-Content ss\Package.swift "`npackage.products += [.library(name: `"MacroSupport`", type: .static, targets: [$targets])]"
Set-Location ss
Measure-Command { swift build -c release -debug-info-format none --product MacroSupport --build-system native | Out-Host } | Select-Object TotalSeconds  # REPORT
$bin = (swift build -c release --build-system native --show-bin-path)
New-Item -ItemType Directory "$P\stage\lib","$P\stage\Modules" -Force | Out-Null
$libs = Get-ChildItem -Recurse "$P\ss\.build" -File | Where-Object { $_.Name -match '^(lib)?MacroSupport\.(lib|a)$' }
$libs | Select-Object FullName, Length | Format-List                                    # REPORT (where SwiftPM put the static library)
Copy-Item $libs[0].FullName "$P\stage\lib\MacroSupport.lib"
$mods = Get-ChildItem -Recurse $bin -Filter *.swiftmodule | Where-Object { -not $_.PSIsContainer }
$mods | Copy-Item -Destination "$P\stage\Modules\"
"$($mods.Count) swiftmodules"                                                            # REPORT (expect ~29)
Set-Location "$P\stage"
$mirror = "$P\mirror\swift-syntax\604.0.0"; New-Item -ItemType Directory $mirror -Force | Out-Null
$name = "$tag-windows_x86_64"
tar.exe -a -c -f "$mirror\$name-MacroSupport.zip" lib Modules    # bsdtar zip: forward-slash entries
Set-Location $P

# --- Part C: sign the manifest with a throwaway CA (SwiftPM requires a code-signing leaf) ---
New-Item -ItemType Directory certs -Force | Out-Null; Set-Location certs
"basicConstraints=critical,CA:FALSE`nkeyUsage=critical,digitalSignature`nextendedKeyUsage=critical,codeSigning" | Set-Content leaf.ext
openssl req -x509 -newkey rsa:2048 -nodes -keyout root.key -out root.pem -days 3650 -subj "/CN=Local Prebuilts Root/O=Local" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj "/CN=Local Prebuilts Signer/O=Local/OU=LOCAL/UID=LOCAL"
openssl x509 -req -in leaf.csr -CA root.pem -CAkey root.key -CAcreateserial -out leaf.pem -days 825 -extfile leaf.ext
openssl x509 -in root.pem -outform der -out root.cer
openssl x509 -in leaf.pem -outform der -out leaf.cer
Set-Location $P
$products = "SwiftBasicFormat,SwiftCompilerPlugin,SwiftDiagnostics,SwiftIDEUtils,SwiftIfConfig,SwiftWarningControl,SwiftLexicalLookup,SwiftOperators,SwiftParser,SwiftParserDiagnostics,SwiftRefactor,SwiftSyntax,SwiftSyntaxBuilder,SwiftSyntaxMacros,SwiftSyntaxMacroExpansion,SwiftSyntaxMacrosTestSupport,SwiftSyntaxMacrosGenericTestSupport,_SwiftCompilerPluginMessageHandling,_SwiftLibraryPluginProvider"
python -I "$Here\sign_manifest.py" "$mirror\$name-MacroSupport.zip" "$mirror\$name.json" certs\leaf.key certs\leaf.cer certs\root.cer $products "Sources/_SwiftSyntaxCShims/include,Sources/_SwiftLibraryPluginProviderCShims/include"

# --- Part D: clean consumer build against the self-hosted prebuilt ---
Set-Location "$P\consumer"; Remove-Item -Recurse -Force .build -ErrorAction SilentlyContinue
$url = "file:///" + ($P -replace '\\','/') + "/mirror"
$flags = @("--cache-path", "$P\cache", "--experimental-prebuilts-download-url", $url, "--experimental-prebuilts-root-cert", "$P\certs\root.cer")
swift package resolve @flags
Get-ChildItem .build\prebuilts\swift-syntax\604.0.0 | Select-Object Name                 # REPORT (expect .json, .zip, extracted dir)
# Native tools write progress to stderr; that must not stop the script from here on.
$ErrorActionPreference = "Continue"
function Get-SyntaxModules($log) {
    @(Select-String -Path $log -Pattern '-module-name (Swift\w+)' -AllMatches | ForEach-Object { $_.Matches } |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
}
$sw = [Diagnostics.Stopwatch]::StartNew(); swift build -v @flags *> build.log; $code = $LASTEXITCODE; $sw.Stop()
Write-Host "REPORT prebuilt build: exit code $code, $([int]$sw.Elapsed.TotalSeconds) s"
$mods = Get-SyntaxModules build.log
Write-Host "REPORT swift-syntax modules compiled with the prebuilt: $($mods.Count) $($mods -join ',')"
Select-String -Path build.log -Pattern 'error:' | Select-Object -First 10 | ForEach-Object { Write-Host "REPORT $($_.Line)" }
if ($code -ne 0) { Get-Content build.log -Tail 40 | ForEach-Object { Write-Host $_ } }
swift run @flags App 2>&1 | ForEach-Object { Write-Host "REPORT app: $_" }
# Baseline: the same clean build without any prebuilt.
Remove-Item -Recurse -Force .build
$sw = [Diagnostics.Stopwatch]::StartNew(); swift build -v --disable-experimental-prebuilts *> base.log; $baseCode = $LASTEXITCODE; $sw.Stop()
Write-Host "REPORT baseline build: exit code $baseCode, $([int]$sw.Elapsed.TotalSeconds) s"
Write-Host "REPORT swift-syntax modules compiled in the baseline: $((Get-SyntaxModules base.log).Count)"
if ($code -ne 0 -or $mods.Count -ne 0) { exit 1 }
