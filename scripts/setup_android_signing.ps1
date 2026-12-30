param(
    [switch]$Force,
    [string]$Alias = 'studynotes'
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$keystorePath = Join-Path $repoRoot 'android\app\upload-keystore.jks'
$keyPropsPath = Join-Path $repoRoot 'android\key.properties'
$secretsOutPath = Join-Path $repoRoot 'android\github-secrets-NAO-COMMITAR.txt'

function Find-Keytool {
    $cmd = Get-Command keytool -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $candidates = @()
    if ($env:JAVA_HOME) {
        $candidates += (Join-Path $env:JAVA_HOME 'bin\keytool.exe')
    }
    $candidates += 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe'

    foreach ($root in @('C:\Program Files\Java', 'C:\Program Files\Eclipse Adoptium', 'C:\Program Files\Microsoft')) {
        if (Test-Path $root) {
            $found = Get-ChildItem -Path $root -Recurse -Filter 'keytool.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $candidates += $found.FullName }
        }
    }

    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    return $null
}

$keytool = Find-Keytool
if (-not $keytool) {
    Write-Error 'keytool.exe nao encontrado. Instale o JDK 17/21 ou o Android Studio e rode novamente.'
    exit 1
}

if ((Test-Path $keystorePath) -and (-not $Force)) {
    Write-Host "Keystore ja existe em: $keystorePath" -ForegroundColor Yellow
    Write-Host 'Para manter atualizacoes Android funcionando, NAO gere outra chave.' -ForegroundColor Yellow
    Write-Host 'Use -Force somente se tiver certeza de que deseja substituir.' -ForegroundColor Yellow
    exit 1
}

# Gera senha aleatoria forte (base64 URL-safe)
$bytes = New-Object byte[] 24
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$rng.Dispose()
$password = ([Convert]::ToBase64String($bytes) -replace '[+/=]', '')

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $keystorePath) | Out-Null

& $keytool -genkeypair `
    -v `
    -keystore $keystorePath `
    -storetype JKS `
    -keyalg RSA `
    -keysize 2048 `
    -validity 10000 `
    -alias $Alias `
    -storepass $password `
    -keypass $password `
    -dname "CN=Caderno de Estudos, OU=App, O=ottonluis15, L=BR, S=SP, C=BR"

if ($LASTEXITCODE -ne 0) {
    Write-Error "Falha ao gerar keystore com keytool (codigo $LASTEXITCODE)."
    exit $LASTEXITCODE
}

$keyPropsContent = @"
storePassword=$password
keyPassword=$password
keyAlias=$Alias
storeFile=upload-keystore.jks
"@
Set-Content -Path $keyPropsPath -Value $keyPropsContent -Encoding ASCII

$base64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystorePath))
$sha256Line = (& $keytool -list -v -keystore $keystorePath -alias $Alias -storepass $password | Select-String 'SHA256:' | Select-Object -First 1).ToString().Trim()

$out = @"
=== CADERNO DE ESTUDOS - SECRETS PARA O GITHUB ACTIONS ===
Cadastre em: GitHub -> Settings -> Secrets and variables -> Actions -> New repository secret

1) ANDROID_KEYSTORE_BASE64
$base64

2) ANDROID_KEYSTORE_PASSWORD
$password

3) ANDROID_KEY_ALIAS
$Alias

4) ANDROID_KEY_PASSWORD
$password

Fingerprint da chave (para conferir nas Releases):
$sha256Line

IMPORTANTE:
- Guarde uma copia segura de android\app\upload-keystore.jks e da senha fora do repositorio.
- Apague este arquivo ($secretsOutPath) depois de cadastrar os 4 secrets no GitHub.
- Este arquivo e a keystore estao protegidos pelo .gitignore.
"@
Set-Content -Path $secretsOutPath -Value $out -Encoding UTF8

Write-Host ''
Write-Host 'Keystore permanente criada com sucesso!' -ForegroundColor Green
Write-Host "  Keystore : $keystorePath"
Write-Host "  Props    : $keyPropsPath"
Write-Host "  Secrets  : $secretsOutPath"
Write-Host "  $sha256Line" -ForegroundColor Cyan
Write-Host ''
Write-Host 'Agora abra android\github-secrets-NAO-COMMITAR.txt, cadastre os 4 secrets no GitHub e apague o arquivo.' -ForegroundColor Yellow
