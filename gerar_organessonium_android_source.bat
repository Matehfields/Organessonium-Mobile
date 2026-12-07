@echo off
setlocal EnableExtensions
title Organessonium - Gerar codigo-fonte Android

rem ============================================================
rem Gera Organessonium-android-source.zip a partir desta pasta.
rem Coloque este .bat na raiz do projeto Flutter, ao lado de
rem pubspec.yaml, e execute-o.
rem
rem Esta exportacao parcial inclui somente o necessario para abrir o projeto no
rem VS Code, executar flutter pub get e compilar para Android.
rem Arquivos locais, caches, builds e chaves sao excluidos.
rem ============================================================

cd /d "%~dp0"
set "ROOT=%CD%"
set "OUT=%ROOT%\Organessonium-android-source.zip"
set "STAGE=%TEMP%\OrganessoniumSource_%RANDOM%_%RANDOM%"

echo.
echo [1/6] Verificando projeto...

if not exist "%ROOT%\pubspec.yaml" (
    echo ERRO: pubspec.yaml nao encontrado.
    echo Coloque este .bat na raiz do projeto Flutter.
    goto :error
)

if not exist "%ROOT%\lib\" (
    echo ERRO: pasta lib nao encontrada.
    goto :error
)

if not exist "%ROOT%\android\" (
    echo ERRO: pasta android nao encontrada.
    goto :error
)

if not exist "%ROOT%\assets\" (
    echo ERRO: pasta assets nao encontrada.
    echo O pubspec do Organessonium referencia arquivos em assets.
    goto :error
)

if exist "%OUT%" del /f /q "%OUT%" >nul 2>&1
if exist "%STAGE%" rmdir /s /q "%STAGE%" >nul 2>&1
mkdir "%STAGE%" >nul 2>&1

if errorlevel 1 (
    echo ERRO: nao foi possivel criar a pasta temporaria.
    goto :error
)

echo [2/6] Copiando Dart e assets...

robocopy "%ROOT%\lib" "%STAGE%\lib" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 goto :copyerror

robocopy "%ROOT%\assets" "%STAGE%\assets" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 goto :copyerror

echo [3/6] Copiando projeto Android sem arquivos locais/sensiveis...

robocopy "%ROOT%\android" "%STAGE%\android" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP ^
 /XD "%ROOT%\android\.gradle" ^
     "%ROOT%\android\.kotlin" ^
     "%ROOT%\android\.idea" ^
     "%ROOT%\android\.git" ^
     "%ROOT%\android\build" ^
     "%ROOT%\android\app\build" ^
     "%ROOT%\android\app\.cxx" ^
 /XF "key.properties" ^
     "local.properties" ^
     "keystore.properties" ^
     "secrets.properties" ^
     "google-services.json" ^
     "firebase_app_id_file.json" ^
     "*.jks" ^
     "*.keystore" ^
     "*.p12" ^
     "*.pfx" ^
     "*.pem" ^
     "*.key" ^
     "*.iml" >nul

if errorlevel 8 goto :copyerror

echo [4/6] Copiando arquivos essenciais da raiz...

for %%F in (
    pubspec.yaml
    pubspec.lock
    analysis_options.yaml
    l10n.yaml
    build.yaml
    dart_test.yaml
    .metadata
    .gitignore
    README.md
    LICENSE
    LICENSE.md
    LICENSE.txt
    CHANGELOG.md
) do (
    if exist "%ROOT%\%%F" copy /y "%ROOT%\%%F" "%STAGE%\%%F" >nul
)

rem Remove caminho de JDK especifico desta maquina.
if exist "%STAGE%\android\gradle.properties" (
    findstr /V /B /C:"org.gradle.java.home=" "%STAGE%\android\gradle.properties" > "%STAGE%\android\gradle.properties.tmp"
    move /y "%STAGE%\android\gradle.properties.tmp" "%STAGE%\android\gradle.properties" >nul
)

rem No projeto privado, release usa android/key.properties.
rem Como esse arquivo NAO pode ser publicado, a copia publica usa
rem a assinatura de debug somente quando key.properties nao existir.
rem Assim "flutter build apk --release" continua compilando.
set "PUBLIC_GRADLE_FILE=%STAGE%\android\app\build.gradle.kts"
if exist "%PUBLIC_GRADLE_FILE%" (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:PUBLIC_GRADLE_FILE; $t=[IO.File]::ReadAllText($p); $q=[char]34; $old='signingConfig = signingConfigs.getByName('+$q+'release'+$q+')'; $nl=[Environment]::NewLine; $new='signingConfig = if (keystorePropertiesFile.exists()) {'+$nl+'                signingConfigs.getByName('+$q+'release'+$q+')'+$nl+'            } else {'+$nl+'                signingConfigs.getByName('+$q+'debug'+$q+')'+$nl+'            }'; if($t.Contains($old)){[IO.File]::WriteAllText($p,$t.Replace($old,$new),[System.Text.UTF8Encoding]::new($false))} else {Write-Host 'AVISO: configuracao de assinatura nao estava no formato esperado; nenhuma alteracao foi feita.'}"
    if errorlevel 1 (
        echo AVISO: nao foi possivel adaptar automaticamente a assinatura do build publico.
    )
)

rem Defesa extra: remove qualquer arquivo sensivel conhecido que
rem eventualmente tenha sido copiado por estar em uma subpasta nova.
for /R "%STAGE%" %%F in (
    key.properties
    local.properties
    keystore.properties
    secrets.properties
    google-services.json
    firebase_app_id_file.json
) do (
    if exist "%%F" del /f /q "%%F" >nul 2>&1
)

for /R "%STAGE%" %%F in (*.jks *.keystore *.p12 *.pfx *.pem) do (
    if exist "%%F" del /f /q "%%F" >nul 2>&1
)

echo [5/6] Criando ZIP...

set "SOURCE_HEAD=indisponivel"
for /f %%H in ('git rev-parse --short HEAD 2^>nul') do set "SOURCE_HEAD=%%H"
(
    echo Organessonium Android
    echo Exportacao parcial para compilacao local
    echo Commit base %SOURCE_HEAD%. Os arquivos podem incluir mudancas locais.
    echo.
    echo Inclui lib, assets, projeto Android e configuracao essencial da raiz.
    echo Exclui test, integration_test, docs, tool, .github e historico Git.
    echo Exclui caches, configuracao da maquina e material de assinatura.
    echo Use o repositorio completo para auditar testes, CI e documentacao.
) > "%STAGE%\SOURCE_EXPORT.txt"
if errorlevel 1 goto :error

where tar >nul 2>&1
if not errorlevel 1 (
    tar -a -c -f "%OUT%" -C "%STAGE%" .
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Compress-Archive -Path $env:STAGE\* -DestinationPath $env:OUT -Force"
)

if errorlevel 1 (
    echo ERRO: falha ao criar o ZIP.
    goto :error
)

echo [6/6] Limpando arquivos temporarios...
rmdir /s /q "%STAGE%" >nul 2>&1

echo.
echo ============================================================
echo PRONTO
echo.
echo Arquivo criado:
echo %OUT%
echo.
echo O ZIP NAO inclui:
echo   - test, integration_test, docs, tool, .github ou historico Git
echo   - android\key.properties
echo   - android\local.properties
echo   - keystores e certificados privados
echo   - caches .gradle e .kotlin
echo   - pastas build
echo   - arquivos de IDE .iml
echo   - configuracoes Firebase/segredos conhecidas
echo.
echo Quem baixar pode executar:
echo   flutter pub get
echo   flutter build apk --release
echo ============================================================
echo.
pause
exit /b 0

:copyerror
echo ERRO: falha ao copiar arquivos para a pasta temporaria.
goto :error

:error
if exist "%STAGE%" rmdir /s /q "%STAGE%" >nul 2>&1
echo.
echo O ZIP nao foi gerado.
pause
exit /b 1
