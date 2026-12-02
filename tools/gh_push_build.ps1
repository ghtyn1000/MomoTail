# ============================================================
# gh_push_build.ps1  —  upload MomoTail to GitHub and run Actions
#                      using the token already stored by GitHub Desktop
#
#   -Stage verify   : check token / API access only
#   -Stage push     : create repo + commit all files + trigger workflow
#   -Stage wait     : poll run, download artifact to dist\
#   -Stage all      : push + wait
#
# The token is never printed. Only its length and the resolved login.
# ============================================================
param(
    [ValidateSet('verify','push','wait','all')]
    [string]$Stage = 'all',
    [string]$RepoName = 'MomoTail',
    [int]$TimeoutMinutes = 20
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Say($m) { Write-Host "[*] $m" -ForegroundColor Cyan }
function Ok($m)  { Write-Host "[+] $m" -ForegroundColor Green }
function Warn($m){ Write-Host "[!] $m" -ForegroundColor Yellow }
function Die($m) { Write-Host "[x] $m" -ForegroundColor Red; exit 1 }

# ---------------------------------------------------------- token from CredMan
if (-not ('CredMan' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class CredMan {
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern bool CredReadW(string target, uint type, uint flags, out IntPtr cred);
    [DllImport("advapi32.dll", SetLastError=true)]
    public static extern void CredFree(IntPtr cred);
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    public struct CREDENTIAL {
        public uint Flags;
        public uint Type;
        public string TargetName;
        public string Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint CredentialBlobSize;
        public IntPtr CredentialBlob;
        public uint Persist;
        public uint AttributeCount;
        public IntPtr Attributes;
        public string TargetAlias;
        public string UserName;
    }
}
"@
}

function Get-GitHubToken {
    $targets = @()
    $raw = cmdkey /list 2>$null
    foreach ($line in $raw) {
        # target may contain spaces: "GitHub - https://api.github.com/user"
        if ($line -match 'Target:\s*(LegacyGeneric:target=.+?)\s*$') {
            $t = $matches[1] -replace '^LegacyGeneric:target=', ''
            if ($t -match 'GitHub') { $targets += $t }
        }
    }
    if ($targets.Count -eq 0) { return $null }

    foreach ($t in $targets) {
        $p = [IntPtr]::Zero
        if ([CredMan]::CredReadW($t, 1, 0, [ref]$p)) {
            try {
                $c = [Runtime.InteropServices.Marshal]::PtrToStructure($p, [type][CredMan+CREDENTIAL])
                if ($c.CredentialBlobSize -gt 0) {
                    $bytes = New-Object byte[] $c.CredentialBlobSize
                    [Runtime.InteropServices.Marshal]::Copy($c.CredentialBlob, $bytes, 0, $bytes.Length)

                    # GitHub Desktop stores the token as UTF-8/ASCII, not UTF-16.
                    $utf8 = [Text.Encoding]::UTF8.GetString($bytes).Trim()
                    if ($utf8 -match '^[A-Za-z0-9_\-\.]{20,}$') { return $utf8 }

                    $u16 = [Runtime.InteropServices.Marshal]::PtrToStringUni($c.CredentialBlob, [int]($c.CredentialBlobSize / 2))
                    if ($u16 -match '^[A-Za-z0-9_\-\.]{20,}$') { return $u16.Trim() }
                }
            } finally { [CredMan]::CredFree($p) }
        }
    }
    return $null
}

# ---------------------------------------------------------- http helpers
$script:ApiBase = 'https://api.github.com'
$script:Token   = $null

function GH([string]$Method, [string]$Path, $Body = $null, [string]$Accept = 'application/vnd.github+json') {
    $headers = @{
        'Authorization'        = "Bearer $($script:Token)"
        'Accept'               = $Accept
        'User-Agent'           = 'MomoTail-Builder'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
    $uri = if ($Path -like 'http*') { $Path } else { "$($script:ApiBase)$Path" }
    $args = @{ Uri = $uri; Method = $Method; Headers = $headers; TimeoutSec = 60 }
    if ($null -ne $Body) {
        $json = if ($Body -is [string]) { $Body } else { $Body | ConvertTo-Json -Depth 20 -Compress }
        $args.Body = [Text.Encoding]::UTF8.GetBytes($json)
        $args.ContentType = 'application/json; charset=utf-8'
    }
    return Invoke-RestMethod @args
}

# ---------------------------------------------------------- file collection
function Get-RepoFiles {
    $exclude = @('MomoTail-src.zip','.theos','packages','dist','build','.git')
    $files = @()
    $root = (Resolve-Path $ProjectRoot).Path
    Get-ChildItem -Path $root -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1) -replace '\\','/'
        foreach ($e in $exclude) {
            if ($rel -eq $e -or $rel.StartsWith("$e/")) { return }
        }
        $files += $_
    }
    return $files
}

# ---------------------------------------------------------- stages
function Stage-Verify {
    if (-not $script:Token) { Die 'no GitHub token found in Windows Credential Manager' }
    Ok "token loaded (length=$($script:Token.Length), prefix=$($script:Token.Substring(0,4))...)"
    $me = GH 'GET' '/user'
    Ok "authenticated as: $($me.login)  (id=$($me.id))"
    try {
        $r = Invoke-WebRequest -Uri "$($script:ApiBase)/user" -Headers @{
            'Authorization' = "Bearer $($script:Token)"; 'User-Agent' = 'MomoTail'; 'Accept' = 'application/vnd.github+json' } -UseBasicParsing -TimeoutSec 30
        $scopes = $r.Headers['x-oauth-scopes']
        if ($scopes) { Ok "scopes: $scopes" } else { Warn "scopes header empty (fine-grained token?)" }
        if ($scopes -and $scopes -notmatch 'workflow') {
            Warn "token has no 'workflow' scope -> pushing .github/workflows will be rejected"
        }
    } catch { Warn "scope probe failed: $($_.Exception.Message)" }
    return $me
}

function Stage-Push {
    $me = Stage-Verify
    $owner = $me.login

    # repo
    $exists = $true
    try { $null = GH 'GET' "/repos/$owner/$RepoName" } catch { $exists = $false }
    if ($exists) {
        Ok "repo exists: $owner/$RepoName"
    } else {
        Say "creating repo $owner/$RepoName (public)"
        $null = GH 'POST' '/user/repos' @{ name = $RepoName; private = $false; auto_init = $false; description = 'MomoTail tweak source' }
        Ok 'repo created'
        Start-Sleep -Seconds 3
    }

    # build tree with inline content (all files are text, <100KB each)
    Say 'collecting files'
    $files = Get-RepoFiles
    if ($files.Count -eq 0) { Die 'no files found' }
    $tree = @()
    foreach ($f in $files) {
        $rel = $f.FullName.Substring((Resolve-Path $ProjectRoot).Path.Length + 1) -replace '\\','/'
        $mode = if ($rel.EndsWith('.sh') -or $rel.EndsWith('.ps1') -or $rel -eq 'build.sh') { '100755' } else { '100644' }
        $text = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
        $tree += @{ path = $rel; mode = $mode; type = 'blob'; content = $text }
    }
    Ok "files: $($tree.Count)"
    $tree | ForEach-Object { "    $($_.path)" }

    # empty repos reject POST /git/trees (409 "Git Repository is empty"),
    # so bootstrap one commit through the contents API first
    $parents = @()
    try {
        $ref = GH 'GET' "/repos/$owner/$RepoName/git/ref/heads/main"
        $parents = @($ref.object.sha)
        Ok "existing main at $($ref.object.sha)"
    } catch {
        Say 'bootstrapping empty repo'
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("bootstrap`n"))
        try {
            $null = GH 'PUT' "/repos/$owner/$RepoName/contents/.bootstrap" @{ message = 'bootstrap'; content = $b64; branch = 'main' }
        } catch {
            # repo may have been auto-initialised with default branch name main; retry once
            Warn "bootstrap failed: $($_.Exception.Message)"
            throw
        }
        Start-Sleep -Seconds 2
        $ref = GH 'GET' "/repos/$owner/$RepoName/git/ref/heads/main"
        $parents = @($ref.object.sha)
        Ok "bootstrap commit: $($ref.object.sha)"
    }

    Say 'creating tree'
    $treeResp = GH 'POST' "/repos/$owner/$RepoName/git/trees" @{ tree = $tree }
    Ok "tree: $($treeResp.sha)"

    Say 'creating commit'
    $commitBody = @{ message = 'MomoTail: roothide/rootless tweak source'; tree = $treeResp.sha; parents = $parents }
    $commit = GH 'POST' "/repos/$owner/$RepoName/git/commits" $commitBody
    Ok "commit: $($commit.sha)"

    Say 'updating ref'
    $null = GH 'PATCH' "/repos/$owner/$RepoName/git/refs/heads/main" @{ sha = $commit.sha; force = $true }
    Ok 'pushed to main'

    Start-Sleep -Seconds 6
    Say 'triggering workflow_dispatch'
    try {
        $null = GH 'POST' "/repos/$owner/$RepoName/actions/workflows/build.yml/dispatches" @{ ref = 'main' }
        Ok 'workflow dispatched'
    } catch {
        Warn "dispatch failed: $($_.Exception.Message)"
        Warn 'push event may already have started the run'
    }

    "REPO=$owner/$RepoName" | Out-File -Encoding ascii (Join-Path $ProjectRoot '.ghrepo')
    return "$owner/$RepoName"
}

function Stage-Wait([string]$repo) {
    if (-not $repo) {
        $f = Join-Path $ProjectRoot '.ghrepo'
        if (Test-Path $f) { $repo = ((Get-Content $f) -replace '^REPO=','').Trim() }
    }
    if (-not $repo) { Die 'unknown repo, run -Stage push first' }

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $run = $null
    Say "waiting for a run of $repo (max $TimeoutMinutes min)"
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 15
        $runs = GH 'GET' "/repos/$repo/actions/runs?per_page=5"
        if ($runs.workflow_runs.Count -gt 0) {
            $run = $runs.workflow_runs[0]
            $status = $run.status
            Write-Host ("    run #{0} status={1} conclusion={2}" -f $run.run_number, $status, $run.conclusion)
            if ($status -eq 'completed') { break }
        }
    }
    if (-not $run) { Die 'no run appeared' }

    if ($run.conclusion -ne 'success') {
        Warn "run finished with: $($run.conclusion)"
        Warn "logs: $($run.html_url)"
        return $null
    }
    Ok "run success: $($run.html_url)"

    Say 'downloading artifact'
    $arts = GH 'GET' "/repos/$repo/actions/runs/$($run.id)/artifacts"
    if ($arts.total_count -eq 0) { Die 'no artifacts' }
    $art = $arts.artifacts[0]
    Ok "artifact: $($art.name) ($('{0:N0}' -f $art.size_in_bytes) bytes)"

    $dist = Join-Path $ProjectRoot 'dist'
    New-Item -ItemType Directory -Force -Path $dist | Out-Null
    $zip = Join-Path $dist 'MomoTail-artifact.zip'
    $client = New-Object Net.HttpClient
    $client.DefaultRequestHeaders.Authorization = New-Object Net.Http.Headers.AuthenticationHeaderValue('Bearer', $script:Token)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('MomoTail')
    $client.DefaultRequestHeaders.Accept.ParseAdd('application/vnd.github+json')
    $resp = $client.GetAsync($art.archive_download_url, [Net.Http.CompletionOption]::ResponseHeadersRead).Result
    $resp.EnsureSuccessStatusCode() | Out-Null
    $fs = [IO.File]::Create($zip)
    $resp.Content.ReadAsStreamAsync().Result.CopyTo($fs)
    $fs.Close()
    Ok "saved: $zip"

    $outDir = Join-Path $dist 'artifact'
    if (Test-Path $outDir) { Remove-Item -Recurse -Force $outDir }
    Expand-Archive -Path $zip -DestinationPath $outDir -Force
    Ok 'extracted:'
    Get-ChildItem $outDir -Recurse -File | ForEach-Object {
        "    {0,-40} {1,10:N0} bytes" -f $_.Name, $_.Length
    }
    return $run
}

# ---------------------------------------------------------- main
$script:Token = Get-GitHubToken
if (-not $script:Token) { Die 'no GitHub token in Credential Manager; sign in with GitHub Desktop first' }

switch ($Stage) {
    'verify' { Stage-Verify | Out-Null }
    'push'   { Stage-Push | Out-Null }
    'wait'   { Stage-Wait $null | Out-Null }
    'all' {
        $repo = Stage-Push
        Stage-Wait $repo | Out-Null
    }
}
