from __future__ import annotations

import gzip
import json
import struct
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
MODULES = ('Manifest', 'Archive', 'Log', 'Historico', 'Apps', 'Drives', 'Backup', 'Restore')


def module_source() -> str:
    parts = []
    for name in MODULES:
        lines = (ROOT / 'modules' / f'{name}.psm1').read_text(encoding='utf-8-sig').splitlines()
        kept = [line for line in lines if not line.startswith('Import-Module (Join-Path $PSScriptRoot') and not line.startswith('Export-ModuleMember ')]
        parts.append('\n'.join(kept))
    return '\n\n'.join(parts)


def bundle_source(modules: str) -> str:
    main = (ROOT / 'MnemoSync.ps1').read_text(encoding='utf-8-sig')
    header = """param([switch]$Teste)

$ErrorActionPreference = 'Stop'
$modules = Join-Path $PSScriptRoot 'modules'
foreach ($name in @('Archive','Log','Drives','Manifest','Historico','Apps','Backup','Restore')) {
    Import-Module (Join-Path $modules ($name + '.psm1')) -Force
}
"""
    if not main.startswith(header):
        raise RuntimeError('O início de MnemoSync.ps1 mudou.')
    main = main[len(header):]
    old_worker = """$code = @'
param($ModuleDir, $ModuleName, $Name, $Values)
Import-Module (Join-Path $ModuleDir ($ModuleName + '.psm1')) -Force
& $Name @Values
'@
    [void]$ps.AddScript($code).AddArgument($modules).AddArgument($ModuleName).AddArgument($FunctionName).AddArgument($Parameters)"""
    new_worker = """$code = @'
param($WorkerCode, $Name, $Values)
. ([scriptblock]::Create($WorkerCode))
& $Name @Values
'@
    [void]$ps.AddScript($code).AddArgument($script:workerCode).AddArgument($FunctionName).AddArgument($Parameters)"""
    if main.count(old_worker) != 1:
        raise RuntimeError('A chamada em segundo plano mudou.')
    main = main.replace(old_worker, new_worker)
    if "\n'@\n" in modules:
        raise RuntimeError('Um módulo contém o fim do bloco de texto.')
    return "$Teste = $false\n$ErrorActionPreference = 'Stop'\n" + modules + "\n$script:workerCode = @'\n" + modules + "\n'@\n" + main


def launcher_source(bootstrap: str) -> str:
    literal = 'L' + json.dumps(bootstrap)
    return r'''#include <windows.h>
#include <shellapi.h>
#include <wchar.h>

static const wchar_t bootstrap[] = PAYLOAD;

static BOOL is_admin(void) {
    SID_IDENTIFIER_AUTHORITY authority = SECURITY_NT_AUTHORITY;
    PSID group = NULL;
    BOOL member = FALSE;
    if (AllocateAndInitializeSid(&authority, 2, SECURITY_BUILTIN_DOMAIN_RID,
            DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0, 0, &group)) {
        CheckTokenMembership(NULL, group, &member);
        FreeSid(group);
    }
    return member;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, LPWSTR args, int show) {
    wchar_t self[MAX_PATH];
    wchar_t system_dir[MAX_PATH];
    wchar_t powershell[MAX_PATH + 80];
    wchar_t command[32767];
    STARTUPINFOW startup = {0};
    PROCESS_INFORMATION process = {0};
    DWORD exit_code = 1;
    (void)instance; (void)previous; (void)args; (void)show;
    if (!GetModuleFileNameW(NULL, self, MAX_PATH)) return 1;
    if (!is_admin()) {
        HINSTANCE result = ShellExecuteW(NULL, L"runas", self, NULL, NULL, SW_SHOWNORMAL);
        return ((INT_PTR)result > 32) ? 0 : 1;
    }
    if (!GetSystemDirectoryW(system_dir, MAX_PATH)) return 1;
    swprintf(powershell, MAX_PATH + 80, L"%ls\\WindowsPowerShell\\v1.0\\powershell.exe", system_dir);
    if (swprintf(command, 32767,
            L"\"%ls\" -NoProfile -ExecutionPolicy Bypass -Sta -Command \"%ls\"",
            powershell, bootstrap) < 0) return 1;
    SetEnvironmentVariableW(L"MNEMOSYNC_LAUNCHER", self);
    startup.cb = sizeof(startup);
    if (!CreateProcessW(powershell, command, NULL, NULL, FALSE, CREATE_NO_WINDOW,
            NULL, NULL, &startup, &process)) {
        MessageBoxW(NULL, L"Não foi possível iniciar o PowerShell do Windows.",
            L"MnemoSync", MB_OK | MB_ICONERROR);
        return 1;
    }
    WaitForSingleObject(process.hProcess, INFINITE);
    GetExitCodeProcess(process.hProcess, &exit_code);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    if (exit_code != 0 && exit_code != 2) {
        MessageBoxW(NULL, L"O MnemoSync fechou com erro. Verifique o PowerShell do Windows.",
            L"MnemoSync", MB_OK | MB_ICONERROR);
    }
    return (int)exit_code;
}
'''.replace('PAYLOAD', literal)


def main() -> None:
    modules = module_source()
    script = bundle_source(modules)
    packed = gzip.compress(script.encode('utf-8'), compresslevel=9, mtime=0)
    bootstrap = (
        "try{Add-Type -AssemblyName System.IO.Compression;"
        "$b=[IO.File]::ReadAllBytes($env:MNEMOSYNC_LAUNCHER);"
        "if([Text.Encoding]::ASCII.GetString($b,$b.Length-8,8) -ne 'MNEMO001'){throw 'Executável inválido.'};"
        "$n=[BitConverter]::ToInt32($b,$b.Length-12);"
        "if($n -lt 1 -or $n -gt $b.Length-12){throw 'Executável inválido.'};"
        "$m=[IO.MemoryStream]::new($b,$b.Length-12-$n,$n);"
        "$z=[IO.Compression.GZipStream]::new($m,[IO.Compression.CompressionMode]::Decompress);"
        "$r=[IO.StreamReader]::new($z,[Text.Encoding]::UTF8);"
        "& ([scriptblock]::Create($r.ReadToEnd()))}"
        "catch{Add-Type -AssemblyName System.Windows.Forms;"
        "[Windows.Forms.MessageBox]::Show($_.Exception.ToString(),'MnemoSync','OK','Error')|Out-Null;exit 2}"
    )
    if len(bootstrap) + 200 > 32767:
        raise RuntimeError('O comando de inicialização passou do limite do Windows.')
    with tempfile.TemporaryDirectory(prefix='MnemoSyncBuild_') as directory:
        source = Path(directory) / 'MnemoSyncLauncher.c'
        resource = Path(directory) / 'MnemoSync.rc'
        resource_object = Path(directory) / 'MnemoSyncResource.o'
        source.write_text(launcher_source(bootstrap), encoding='utf-8')
        resource.write_text(f'1 ICON "{(ROOT / "assets" / "MnemoSync.ico").as_posix()}"\n', encoding='utf-8')
        subprocess.run([
            'x86_64-w64-mingw32-windres', '-O', 'coff', '-i', str(resource), '-o', str(resource_object),
        ], check=True)
        output = ROOT / 'MnemoSync.exe'
        subprocess.run([
            'x86_64-w64-mingw32-gcc', '-municode', '-mwindows', '-O2', '-s',
            '-o', str(output), str(source), str(resource_object), '-lshell32', '-ladvapi32',
        ], check=True)
        with output.open('ab') as executable:
            executable.write(packed)
            executable.write(struct.pack('<I', len(packed)))
            executable.write(b'MNEMO001')
    print(f'{output} ({output.stat().st_size} bytes)')


if __name__ == '__main__':
    main()
