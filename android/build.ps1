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
# Extract only the official runtime classes and native libraries. We never
# import a dependency manifest, network permission or telemetry initializer.
$models=Join-Path $root 'portable\models'
$aar=Join-Path $models 'onnxruntime-android.aar'
$graph=Join-Path $models 'LaMa-192.onnx'
if ((Get-FileHash -LiteralPath $aar).Hash -ne 'd4d50660300ed2c4f38ffdfd5ab5bfa3a22f995f282dda24f42ea3ea55467b49' -or
    (Get-FileHash -LiteralPath $graph).Hash -ne 'd0608e2f13272a84a83790f7ce6fb94e251fc750411a106e2a927631dc5c6abc') {
    throw 'Invalid AI assets. Run python scripts/prepare-portable.py --android.'
}
$runtime=Join-Path $BuildDir 'ort.jar'
$archive=[IO.Compression.ZipFile]::OpenRead($aar)
try {
    [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry('classes.jar'),$runtime,$true)
    foreach ($abi in 'arm64-v8a','armeabi-v7a','x86_64','x86') {
        $location=Join-Path $BuildDir "lib\$abi"
        New-Item -ItemType Directory -Force -Path $location | Out-Null
        foreach ($name in 'libonnxruntime.so','libonnxruntime4j_jni.so'){
            $entry=$archive.GetEntry("jni/$abi/$name")
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,(Join-Path $location $name),$true)
        }
    }
} finally { $archive.Dispose() }
Copy-Item -LiteralPath $graph -Destination "$BuildDir\assets\LaMa-192.onnx" -Force
foreach ($file in 'LaMa.txt','onnxruntime-LICENSE.txt','onnxruntime-ThirdPartyNotices.txt'){
    Copy-Item -LiteralPath "$root\portable\licenses\$file" -Destination "$BuildDir\assets\$file" -Force
}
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
    & "$bt\aapt2.exe" link -o 'base.apk' -I $resourceJar --manifest 'AndroidManifest.xml' -A 'assets' -0 'onnx' 'resources.zip' --min-sdk-version 26 --target-sdk-version 35
    Confirm-ToolResult 'link'
} finally {Pop-Location}
& "$java\javac.exe" '-J-Duser.language=en' '-J-Dfile.encoding=UTF-8' -encoding UTF-8 -source 8 -target 8 -Xlint:-options -bootclasspath "$bt\core-lambda-stubs.jar;$jar" -classpath $runtime -d "$BuildDir\classes" "$PSScriptRoot\MainActivity.java" "$PSScriptRoot\LocalRepair.java"
Confirm-ToolResult 'javac'
& "$java\jar.exe" cf "$BuildDir\app.jar" -C "$BuildDir\classes" .
Confirm-ToolResult 'jar'
& "$java\java.exe" -Xmx512m -cp "$bt\lib\d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib $jar --output "$BuildDir\dex" "$BuildDir\app.jar" $runtime
Confirm-ToolResult 'd8'
& "$java\jar.exe" uf "$BuildDir\base.apk" -C "$BuildDir\dex" classes.dex -C $BuildDir lib
Confirm-ToolResult 'dex packing'
Push-Location -LiteralPath $BuildDir
try {
    & "$bt\zipalign.exe" -f -P 16 4 'base.apk' 'aligned.apk'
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
