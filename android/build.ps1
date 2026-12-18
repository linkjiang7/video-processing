param([string]$Html='', [string]$ToolRoot='', [string]$Icon='', [string]$BuildDir='', [string]$SigningDir='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if (!$Html) {$Html=Join-Path $root 'portable\offline.html'}
if (!$Icon) {$Icon=Join-Path $PSScriptRoot 'mark.png'}
if (!$ToolRoot) {$ToolRoot=Join-Path $root 'toolchain'}
if (!$BuildDir) {$BuildDir=Join-Path $root 'apk-build'}
$ToolRoot=[IO.Path]::GetFullPath($ToolRoot,(Get-Location).Path)
$BuildDir=[IO.Path]::GetFullPath($BuildDir,(Get-Location).Path)
$java=Join-Path $ToolRoot 'jdk\bin'
$bt=Join-Path $ToolRoot 'android-15'
$jar=Join-Path $ToolRoot 'android-35\android.jar'
$sign=if($SigningDir){[IO.Path]::GetFullPath($SigningDir,(Get-Location).Path)}else{Join-Path $root 'signing'}
if($SigningDir -and (!(Test-Path -LiteralPath "$sign\pass.dpapi") -or !(Test-Path -LiteralPath "$sign\yingxia.p12"))){
    throw 'An explicit signing directory must contain the existing signing key and its protected password.'
}
$env:JAVA_HOME=Join-Path $ToolRoot 'jdk'
function Confirm-ToolResult([string]$operation){if($LASTEXITCODE -ne 0){throw "Failed at $operation ($LASTEXITCODE)"}}
New-Item -ItemType Directory -Force -Path $BuildDir,"$BuildDir\classes","$BuildDir\dex","$BuildDir\res\drawable-xxxhdpi","$BuildDir\assets",$sign | Out-Null
Copy-Item -LiteralPath $Html -Destination "$BuildDir\assets\index.html" -Force
Copy-Item -LiteralPath $Icon -Destination "$BuildDir\res\drawable-xxxhdpi\icon.png" -Force
# Some Windows SDK tools cannot read absolute paths containing Han characters.
# Pass local relative resource names to the native tools, but retain Unicode paths for Java.
Copy-Item -LiteralPath "$PSScriptRoot\AndroidManifest.xml" -Destination "$BuildDir\AndroidManifest.xml" -Force
$resourceJar=$jar
if ($jar -match '[^\x00-\x7f]') {
    Copy-Item -LiteralPath $jar -Destination "$BuildDir\platform.jar" -Force
    $resourceJar='platform.jar'
}
Push-Location -LiteralPath $BuildDir
try {
    & "$bt\aapt2.exe" compile --dir 'res' -o 'resources.zip'
    Confirm-ToolResult 'resources'
    & "$bt\aapt2.exe" link -o 'base.apk' -I $resourceJar --manifest 'AndroidManifest.xml' -A 'assets' 'resources.zip' --min-sdk-version 26 --target-sdk-version 35
    Confirm-ToolResult 'link'
} finally {Pop-Location}
& "$java\javac.exe" '-J-Duser.language=en' '-J-Dfile.encoding=UTF-8' -encoding UTF-8 -source 8 -target 8 -Xlint:-options -bootclasspath "$bt\core-lambda-stubs.jar;$jar" -d "$BuildDir\classes" "$PSScriptRoot\MainActivity.java"
Confirm-ToolResult 'javac'
& "$java\jar.exe" cf "$BuildDir\app.jar" -C "$BuildDir\classes" .
Confirm-ToolResult 'jar'
& "$java\java.exe" -Xmx512m -cp "$bt\lib\d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib $jar --output "$BuildDir\dex" "$BuildDir\app.jar"
Confirm-ToolResult 'd8'
& "$java\jar.exe" uf "$BuildDir\base.apk" -C "$BuildDir\dex" classes.dex
Confirm-ToolResult 'dex packing'
Push-Location -LiteralPath $BuildDir
try {
    & "$bt\zipalign.exe" -f -p 4 'base.apk' 'aligned.apk'
    Confirm-ToolResult 'alignment'
} finally {Pop-Location}
$pwdPath=Join-Path $sign 'pass.dpapi'
$ks=Join-Path $sign 'yingxia.p12'
if (!(Test-Path -LiteralPath $pwdPath)) {
    if (Test-Path -LiteralPath $ks){throw 'Keystore exists, password unavailable'}
    $key=[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    ConvertTo-SecureString -String $key -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $pwdPath -Encoding Ascii
}
$secret=Get-Content -LiteralPath $pwdPath | ConvertTo-SecureString
$env:YX_APK_SIGN=([System.Net.NetworkCredential]::new('user',$secret)).Password
try {
    if (!(Test-Path -LiteralPath $ks)) {
        & "$java\keytool.exe" -genkeypair -alias yingxia -keyalg RSA -keysize 3072 -sigalg SHA256withRSA -validity 10000 -dname 'CN=Yingxia Local, O=Yingxia, C=CN' -keystore $ks -storetype PKCS12 -storepass:env YX_APK_SIGN -keypass:env YX_APK_SIGN
        Confirm-ToolResult 'key generation'
    }
    & "$java\java.exe" -jar "$bt\lib\apksigner.jar" sign --ks $ks --ks-key-alias yingxia --ks-pass env:YX_APK_SIGN --key-pass env:YX_APK_SIGN --out "$BuildDir\yingxia.apk" "$BuildDir\aligned.apk"
    Confirm-ToolResult 'signing'
} finally { $env:YX_APK_SIGN=$null }
& "$java\java.exe" -jar "$bt\lib\apksigner.jar" verify --verbose --print-certs "$BuildDir\yingxia.apk"
Confirm-ToolResult 'signature'
Push-Location -LiteralPath $BuildDir
try {
    & "$bt\aapt.exe" dump badging 'yingxia.apk' | Select-String 'package:|sdkVersion|targetSdkVersion|uses-permission|application-label:|launchable-activity'
    Confirm-ToolResult 'badging'
} finally {Pop-Location}
Get-Item -LiteralPath "$BuildDir\yingxia.apk" | Format-List FullName,Length
