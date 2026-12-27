# Збирач даних для порталу «Новини для комітетів АУБ»
# Джерела: НБУ (нормативні акти + новини/обговорення), Верховна Рада (новини + новини комітетів),
#          Кабмін (RSS), Google News (тематичні запити кожного комітету + запити про події/форуми).
# Результат: data.js (його читає index.html), store.json (накопичувальна база), log.txt
# Запуск:  powershell -ExecutionPolicy Bypass -File collect.ps1 [-NoGoogle] [-Rebuild] [-Open]
#   -Rebuild  нічого не завантажувати, лише заново відібрати новини з store.json

param(
    [switch]$NoGoogle,
    [switch]$Rebuild,
    [switch]$Open
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Inv = [Globalization.CultureInfo]::InvariantCulture
$started = Get-Date
$logPath = Join-Path $Root 'log.txt'
function Write-Log([string]$msg) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $msg"
    Write-Host $line
    Add-Content -Path $logPath -Value $line -Encoding UTF8
}

$cfg = Get-Content -Raw -Encoding UTF8 (Join-Path $Root 'committees.json') | ConvertFrom-Json
$now = Get-Date

# ---------- допоміжні функції ----------
function Get-Web([string]$Url, [string]$Post = $null) {
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) aub-committee-portal/1.0')
    $wc.Headers.Add('Accept-Language', 'uk,en;q=0.5')
    if ($Post) {
        $wc.Headers.Add('X-Requested-With', 'XMLHttpRequest')
        $wc.Headers.Add('Content-Type', 'application/x-www-form-urlencoded')
        return $wc.UploadString($Url, $Post)
    }
    return $wc.DownloadString($Url)
}

function Clean([string]$s) {
    if (-not $s) { return '' }
    $s = [regex]::Replace($s, '<[^>]+>', ' ')
    $s = [Net.WebUtility]::HtmlDecode($s)
    return ([regex]::Replace($s, '\s+', ' ')).Trim()
}

function Get-UaMonth([string]$w) {
    $w = $w.ToLower()
    $map = [ordered]@{ 'січ'=1; 'лют'=2; 'бер'=3; 'квіт'=4; 'трав'=5; 'черв'=6; 'лип'=7; 'серп'=8; 'вер'=9; 'жовт'=10; 'лист'=11; 'груд'=12 }
    foreach ($k in $map.Keys) { if ($w.StartsWith($k)) { return $map[$k] } }
    return 0
}

function New-UaDate($d, $mon, $y, $hh = 0, $mm = 0) {
    $m = Get-UaMonth $mon
    if ($m -le 0) { return $null }
    try { return Get-Date -Year ([int]$y) -Month $m -Day ([int]$d) -Hour ([int]$hh) -Minute ([int]$mm) -Second 0 -Millisecond 0 } catch { return $null }
}

function Parse-RssDate([string]$s) {
    $dto = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($s.Trim(), $Inv, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$dto)) { return $dto.LocalDateTime }
    return $null
}
function New-Rec($source, $publisher, $title, $url, $date, $tags, $kind) {
    [pscustomobject]@{ Source=$source; Publisher=$publisher; Title=$title; Url=$url; Date=$date; Tags=$tags; Kind=$kind }
}

function Parse-Rss([string]$xmlText, [string]$sourceName, [string]$kind) {
    $out = New-Object System.Collections.ArrayList
    [xml]$x = $xmlText
    foreach ($it in $x.rss.channel.item) {
        $title = Clean ([string]$it.title)
        $pub = ''
        if ($it.source) { $pub = Clean ([string]$it.source.'#text') }
        if ($pub) { $title = $title -replace (' - ' + [regex]::Escape($pub) + '$'), '' }
        [void]$out.Add((New-Rec $sourceName $pub $title ([string]$it.link) (Parse-RssDate ([string]$it.pubDate)) '' $kind))
    }
    return $out
}

# ---------- збирачі ----------
function Get-NbuActs {
    # Нормативно-правові акти НБУ (постанови, рішення тощо) — перші 6 сторінок пошуку
    $out = New-Object System.Collections.ArrayList
    for ($p = 1; $p -le 6; $p++) {
        $html = Get-Web "https://bank.gov.ua/ua/legislation/search?regulatory_acts=1&page=$p"
        foreach ($b in ($html -split 'class="row cols search-result"') | Select-Object -Skip 1) {
            $a = [regex]::Match($b, '<a href="(/ua/legislation/[^"]+)">\s*<div class="title[^"]*">([\s\S]*?)</div>')
            if (-not $a.Success) { continue }
            $t = [regex]::Match($b, '<time>\s*(\d{1,2}) (\S+) (\d{4})')
            $date = if ($t.Success) { New-UaDate $t.Groups[1].Value $t.Groups[2].Value $t.Groups[3].Value 12 0 } else { $null }
            $num = [regex]::Match($b, 'class="mark">\s*(№\s*[^<]+)<').Groups[1].Value.Trim()
            $cat = Clean ([regex]::Match($b, 'class="category h4">([^<]+)').Groups[1].Value)
            $title = Clean $a.Groups[2].Value
            $label = (@($cat, $num) | Where-Object { $_ }) -join ' '
            [void]$out.Add((New-Rec 'НБУ' $label $title ('https://bank.gov.ua' + $a.Groups[1].Value) $date $cat 'nbu-act'))
        }
        Start-Sleep -Milliseconds 500
    }
    return $out
}

function Get-NbuNews {
    $html = Get-Web 'https://bank.gov.ua/ua/component/source/news/all' 'perPage=100'
    $out = New-Object System.Collections.ArrayList
    foreach ($b in ([regex]::Split($html, '<div class="collection-item ') | Select-Object -Skip 1)) {
        $a = [regex]::Match($b, '<a href="(/ua/news/[^"]+)"[^>]*>([\s\S]*?)</a>')
        if (-not $a.Success) { continue }
        $t = [regex]::Match($b, '<time>\s*(\d{1,2}) (\S+) (\d{4}) (\d{2}):(\d{2})')
        $date = if ($t.Success) { New-UaDate $t.Groups[1].Value $t.Groups[2].Value $t.Groups[3].Value $t.Groups[4].Value $t.Groups[5].Value } else { $null }
        $tags = ([regex]::Matches($b, 'data-tags="[^"]*"[^>]*>([^<]+)</a>') | ForEach-Object { Clean $_.Groups[1].Value }) -join ', '
        [void]$out.Add((New-Rec 'НБУ' 'Новини НБУ' (Clean $a.Groups[2].Value) ('https://bank.gov.ua' + $a.Groups[1].Value) $date $tags 'nbu-news'))
    }
    # Блок «Обговорення» на сторінці «Нормотворча діяльність»
    try {
        $h2 = Get-Web 'https://bank.gov.ua/ua/regulatory-activity'
        $i = $h2.IndexOf('widget-newsFeed')
        if ($i -gt 0) {
            $seg = $h2.Substring($i, [Math]::Min(20000, $h2.Length - $i))
            foreach ($m in [regex]::Matches($seg, '<a href="(/ua/news/[^"]+)">([\s\S]*?)</a>[\s\S]*?<time>\s*(\d{1,2}) (\S+) (\d{4})')) {
                $date = New-UaDate $m.Groups[3].Value $m.Groups[4].Value $m.Groups[5].Value 12 0
                [void]$out.Add((New-Rec 'НБУ' 'Обговорення НБУ' (Clean $m.Groups[2].Value) ('https://bank.gov.ua' + $m.Groups[1].Value) $date 'обговорення' 'nbu-discussion'))
            }
        }
    } catch { Write-Log "НБУ обговорення: $($_.Exception.Message)" }
    return $out
}

function Get-Rada {
    $out = New-Object System.Collections.ArrayList
    foreach ($section in @('Novyny', 'news_kom')) {
        $pub = if ($section -eq 'news_kom') { 'Новини комітетів ВРУ' } else { 'Новини ВРУ' }
        $html = Get-Web "https://www.rada.gov.ua/news/$section"
        foreach ($b in ($html -split '<!-- timeline-block -->') | Select-Object -Skip 1) {
            $d = [regex]::Match($b, 'timeline-block__date">\s*(\d{1,2})(?:&nbsp;|\s)+(\S+?)(?:&nbsp;|\s)+(\d{4})')
            $day = if ($d.Success) { New-UaDate $d.Groups[1].Value $d.Groups[2].Value $d.Groups[3].Value 12 0 } else { $null }
            foreach ($a in [regex]::Matches($b, '<a href="(/news/[^"]+/\d+\.html)">([\s\S]*?)</a>')) {
                [void]$out.Add((New-Rec 'Верховна Рада' $pub (Clean $a.Groups[2].Value) ('https://www.rada.gov.ua' + $a.Groups[1].Value) $day '' 'rada'))
            }
        }
    }
    return $out
}

function Get-Kmu { Parse-Rss (Get-Web 'https://www.kmu.gov.ua/api/rss') 'Кабмін' 'kmu' }

function Get-Feeds {
    # прямі RSS видань: на відміну від Google News дають справжні посилання на статті
    $out = New-Object System.Collections.ArrayList
    foreach ($f in $cfg.rssFeeds) {
        try {
            $r = Invoke-WebRequest $f.url -UseBasicParsing -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36' -TimeoutSec 20
            $ms = New-Object IO.MemoryStream
            $r.RawContentStream.Position = 0
            $r.RawContentStream.CopyTo($ms)
            $xml = [Text.Encoding]::UTF8.GetString($ms.ToArray()).TrimStart([char]0xFEFF).Trim()
            foreach ($x in (Parse-Rss $xml 'Медіа' 'rss')) {
                $x.Publisher = $f.name
                if ($f.official) { $x.Source = $f.name; $x.Kind = 'official' }
                [void]$out.Add($x)
            }
        } catch { $script:errors += "RSS $($f.name): тимчасово недоступно" }
    }
    return $out
}

function Get-Aub {
    # RSS сайту АУБ (WebClient сервер обриває, тому Invoke-WebRequest з браузерним UA)
    $r = Invoke-WebRequest 'https://aub.org.ua/feed/' -UseBasicParsing -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36' -TimeoutSec 60
    $ms = New-Object IO.MemoryStream
    $r.RawContentStream.Position = 0
    $r.RawContentStream.CopyTo($ms)
    $xml = [Text.Encoding]::UTF8.GetString($ms.ToArray()).TrimStart([char]0xFEFF)
    $out = Parse-Rss $xml 'АУБ' 'aub'
    foreach ($x in $out) { $x.Publisher = 'Новини АУБ' }
    return $out
}

function Get-GoogleNews {
    $out = New-Object System.Collections.ArrayList
    $queries = New-Object System.Collections.ArrayList
    foreach ($c in $cfg.committees) { foreach ($q in $c.googleNewsQueries) { [void]$queries.Add(@($q, 'media')) } }
    
    $n = 0
    foreach ($pair in $queries) {
        $q = $pair[0]; $n++
        $days = $cfg.googleNewsDays
        $url = 'https://news.google.com/rss/search?q=' + [Uri]::EscapeDataString("$q when:${days}d") + '&hl=uk&gl=UA&ceid=UA:uk'
        try {
            $r = Parse-Rss (Get-Web $url) 'Медіа' $pair[1]
            foreach ($x in $r) { [void]$out.Add($x) }
        } catch { $script:errors += "Google News «$q»: тимчасово недоступно" }
        Write-Host "`r  Google News: $n/$($queries.Count)" -NoNewline
        Start-Sleep -Milliseconds 1500
    }
    Write-Host ''
    return $out
}

# ---------- збір ----------
$records = New-Object System.Collections.ArrayList
$errors = @()
$collectors = [ordered]@{ 'НБУ: нормативні акти' = 'Get-NbuActs'; 'НБУ: новини' = 'Get-NbuNews'; 'Верховна Рада' = 'Get-Rada'; 'Кабмін' = 'Get-Kmu'; 'АУБ' = 'Get-Aub'; 'RSS видань' = 'Get-Feeds'; 'Google News' = 'Get-GoogleNews' }
foreach ($k in $collectors.Keys) {
    if ($Rebuild -or ($NoGoogle -and $k -eq 'Google News')) { continue }
    try {
        $r = & $collectors[$k]
        foreach ($x in $r) { [void]$records.Add($x) }
        Write-Log "$k — $(@($r).Count) записів"
    } catch {
        $errors += "${k}: $($_.Exception.Message)"
        Write-Log "$k — ПОМИЛКА: $($_.Exception.Message)"
    }
}

# ---------- накопичувальна база ----------
function Get-Key([string]$title) { ([regex]::Replace($title.ToLower(), '[^\p{L}\p{N}]', '')) }
function Fmt($d) { if ($d) { $d.ToString('yyyy-MM-ddTHH:mm', $Inv) } else { '' } }
function ParseD([string]$s) { if ($s) { try { [datetime]::ParseExact($s, 'yyyy-MM-ddTHH:mm', $Inv) } catch { $null } } else { $null } }

$storePath = Join-Path $Root 'store.json'
$store = @{}
if (Test-Path $storePath) {
    $raw = Get-Content -Raw -Encoding UTF8 $storePath
    if ($raw.Trim()) {
        foreach ($p in ($raw | ConvertFrom-Json).PSObject.Properties) {
            $v = $p.Value
            $store[$p.Name] = @{ t=$v.t; u=$v.u; d=$v.d; s=$v.s; p=$v.p; g=$v.g; k=$v.k; fs=$v.fs }
        }
    }
}
$nowS = Fmt $now
$added = 0
foreach ($r in $records) {
    if (-not $r.Title -or $r.Title.Length -lt 8) { continue }
    $key = Get-Key $r.Title
    if ($key.Length -gt 120) { $key = $key.Substring(0, 120) }
    if ($store.ContainsKey($key)) {
        $e = $store[$key]
        if (-not $e.d -and $r.Date) { $e.d = Fmt $r.Date }
        # офіційне джерело важливіше за медіа
        if ($e.s -eq 'Медіа' -and ($r.Source -ne 'Медіа' -or ($r.Kind -eq 'rss' -and $e.u -like '*news.google.com*'))) { $e.s = $r.Source; $e.p = $r.Publisher; $e.u = $r.Url; $e.k = $r.Kind }
        if ($r.Tags -and -not $e.g) { $e.g = $r.Tags }
        if ($e.k -eq 'media' -and $r.Kind -eq 'events-query') { $e.k = 'events-query' }
    } else {
        $store[$key] = @{ t=$r.Title; u=$r.Url; d=(Fmt $r.Date); s=$r.Source; p=$r.Publisher; g=$r.Tags; k=$r.Kind; fs=$nowS }
        $added++
    }
}
# очищення старого
$cut = $now.AddDays(-[int]$cfg.retentionDays)
foreach ($key in @($store.Keys)) {
    $e = $store[$key]
    $d = ParseD $e.d; if (-not $d) { $d = ParseD $e.fs }
    if (-not $d -or $d -lt $cut) { $store.Remove($key) }
}

# ---------- JSON-серіалізація (власна: PS 5.1 ConvertTo-Json повільний і псує дати) ----------
function JS([string]$s) {
    if ($null -eq $s) { return '""' }
    $s = $s.Replace('\', '\\').Replace('"', '\"').Replace("`n", ' ').Replace('<', '\u003c').Replace([string][char]0x2028, ' ').Replace([string][char]0x2029, ' ')
    $s = [regex]::Replace($s, '[\x00-\x1F]', ' ')
    return '"' + $s + '"'
}

$sbS = New-Object Text.StringBuilder
[void]$sbS.Append('{')
$first = $true
foreach ($key in $store.Keys) {
    $e = $store[$key]
    if (-not $first) { [void]$sbS.Append(",`n") }; $first = $false
    [void]$sbS.Append((JS $key) + ':{"t":' + (JS $e.t) + ',"u":' + (JS $e.u) + ',"d":' + (JS $e.d) + ',"s":' + (JS $e.s) + ',"p":' + (JS $e.p) + ',"g":' + (JS $e.g) + ',"k":' + (JS $e.k) + ',"fs":' + (JS $e.fs) + '}')
}
[void]$sbS.Append('}')
[IO.File]::WriteAllText($storePath, $sbS.ToString(), (New-Object Text.UTF8Encoding $false))

# ---------- відбір: лише те, що варто надіслати в чат комітету ----------
$opts = [Text.RegularExpressions.RegexOptions]'IgnoreCase'
function RX([string]$p) { if ($p) { New-Object Regex ($p, $opts) } else { $null } }
$reEvents = RX 'форум\w*|конференц\w*|кругл\w* ст(іл|ол)\w*|вебінар\w*|саміт\w*|семінар\w*'
$reDiscuss = RX 'обговоренн\w*|громадськ\w* обговор\w*|проєкт\w* (постанов|положен|змін)\w*'
$reLaw = RX 'законопроєкт\w*|законопроект\w*|\bзакон(и|у|ом|ів)?\b|Верховн\w* Рад\w*|\bРада\b'
$reCourt = RX 'Верховн\w* Суд\w*|Велик\w* Палат\w*'
$reAllow = RX $cfg.mediaAllow
$exclude = @($cfg.excludePatterns | ForEach-Object { RX $_ })
$topics = @($cfg.storyTopics | ForEach-Object { RX $_ })
$signals = @($cfg.signals | ForEach-Object { [pscustomobject]@{ R=(RX $_.pattern); W=[int]$_.weight } })
$comms = @($cfg.committees | ForEach-Object { [pscustomobject]@{ Id=$_.id; Core=(RX $_.core); Strong=(RX $_.strong); Context=(RX $_.context); Exclude=(RX $_.exclude) } })
$today = $now.Date
$windowCut = $today.AddDays(-[int]$cfg.windowDays)

function Get-Category($e) {
    if ($e.k -eq 'nbu-act') { return 'acts' }
    if ($e.k -eq 'nbu-discussion' -or $reDiscuss.IsMatch($e.t)) { return 'discussion' }
    if ($reCourt.IsMatch($e.t)) { return 'court' }
    if ($e.k -eq 'rada' -or $e.k -eq 'kmu' -or $reLaw.IsMatch($e.t)) { return 'law' }
    if ($e.k -eq 'aub') { return 'aub' }
    if ($e.k -like 'nbu*' -or $e.k -eq 'official') { return 'nbu' }
    return 'media'
}

# основи слів заголовка — щоб упізнати ту саму новину в різних виданнях
$stop = @('україн','націо','банку','новий','нових','нові','після','через','щодо','який','якої','яких','мільй','млрд','року','2026','2027')
function Get-Stems([string]$t) {
    $h = @{}
    $t = $t.ToLower() -replace 'нацбанк\w*|національн\w* банк\w*( україни)?', 'нбу' -replace 'фінансов\w* компані\w*', 'фінкомпаній' -replace 'штучн\w* інтелект\w*', 'шішка'
    foreach ($m in [regex]::Matches($t, '[\p{L}\p{N}]{4,}')) {
        $w = $m.Value; if ($w.Length -gt 5) { $w = $w.Substring(0, 5) }
        if ($stop -notcontains $w) { $h[$w] = 1 }
    }
    return $h
}
function Test-Same($a, $b) {
    if ([Math]::Abs(($a.Date - $b.Date).TotalDays) -gt 7) { return $false }
    if ($a.Media -or $b.Media) { foreach ($r in $topics) { if ($r.IsMatch($a.E.t) -and $r.IsMatch($b.E.t)) { return $true } } }
    $n = 0; foreach ($w in $a.Stems.Keys) { if ($b.Stems.ContainsKey($w)) { $n++ } }
    $min = [Math]::Min($a.Stems.Count, $b.Stems.Count)
    # два повідомлення одного відомства — різні новини, якщо заголовки не збігаються майже дослівно
    if ($a.Rank -eq 3 -and $b.Rank -eq 3 -and $a.E.s -eq $b.E.s) { return ($min -ge 3 -and ($n / [Math]::Max($a.Stems.Count, $b.Stems.Count)) -ge 0.85) }
    return ($n -ge 3 -and $min -gt 0 -and ($n / $min) -ge 0.5)
}

# 1) кандидати
$cands = New-Object System.Collections.ArrayList
foreach ($key in $store.Keys) {
    $e = $store[$key]
    $d = ParseD $e.d; if (-not $d) { $d = ParseD $e.fs }
    if (-not $d -or $d -lt $windowCut -or $d -gt $now.AddDays(1)) { continue }
    $isMedia = ($e.s -eq 'Медіа')
    if ($isMedia -and -not ($e.p -and $reAllow.IsMatch($e.p))) { continue }
    if ($reEvents.IsMatch($e.t)) { continue }   # заходи — лише з events.json
    $skip = $false
    foreach ($x in $exclude) { if ($x.IsMatch($e.t)) { $skip = $true; break } }
    if ($skip) { continue }
    $sig = 0
    foreach ($s in $signals) { if ($s.R.IsMatch($e.t)) { $sig += $s.W } }
    $sig = [Math]::Min($sig, 8)
    # джерело: офіційне > пряме посилання > Google News
    $rank = if (-not $isMedia) { 3 } elseif ($e.u -notlike '*news.google.com*') { 1 } else { 0 }
    [void]$cands.Add([pscustomobject]@{ E=$e; Date=$d; Media=$isMedia; Sig=$sig; Rank=$rank; Stems=(Get-Stems $e.t); Rel=@{}; More=@{} })
}

# 2) для кожного комітету: тема + бал -> злиття передруків -> найкращі N
$perCommittee = @{}
$chosen = New-Object System.Collections.ArrayList
for ($ci = 0; $ci -lt $comms.Count; $ci++) {
    $c = $comms[$ci]
    $pool = New-Object System.Collections.ArrayList
    foreach ($x in $cands) {
        $t = $x.E.t
        if (-not $c.Core.IsMatch($t)) { continue }
        if ($c.Exclude -and $c.Exclude.IsMatch($t)) { continue }
        if ($x.Media -and $c.Context -and -not $c.Context.IsMatch($t)) { continue }
        $score = $x.Sig + $x.Rank
        if ($c.Strong -and $c.Strong.IsMatch($t)) { $score += 3 }
        $min = if ($x.Media) { [int]$cfg.minMedia } else { [int]$cfg.minOfficial }
        # медіа без жодної ознаки «щось змінилося» — не для чату
        if ($x.Media -and $x.Sig -lt 2) { continue }
        if ($score -lt $min) { continue }
        [void]$pool.Add([pscustomobject]@{ X=$x; S=$score; N=1 })
    }
    $leads = New-Object System.Collections.ArrayList
    foreach ($p in ($pool | Sort-Object @{e={$_.X.Rank};Descending=$true}, @{e={$_.S};Descending=$true}, @{e={$_.X.Date}})) {
        $dup = $null
        foreach ($l in $leads) { if (Test-Same $p.X $l.X) { $dup = $l; break } }
        if ($dup) { $dup.N++; if ($p.S -gt $dup.S) { $dup.S = $p.S } } else { [void]$leads.Add($p) }
    }
    # про що пишуть кілька видань — важливіше
    $best = @($leads | Sort-Object @{e={$_.S + [Math]::Min($_.N - 1, 3)};Descending=$true}, @{e={$_.X.Date};Descending=$true} | Select-Object -First ([int]$cfg.maxPerCommittee))
    foreach ($b in $best) {
        if (-not $chosen.Contains($b.X)) { [void]$chosen.Add($b.X) }
        $b.X.Rel[$ci] = $b.S + [Math]::Min($b.N - 1, 3)
    }
    $perCommittee[$c.Id] = $best.Count
}

$rows = New-Object System.Collections.ArrayList
foreach ($x in $chosen) {
    $e = $x.E
    $rel = @($x.Rel.Keys | Sort-Object | ForEach-Object { "[$_,$($x.Rel[$_])]" }) -join ','
    [void]$rows.Add('{"t":' + (JS $e.t) + ',"u":' + (JS $e.u) + ',"d":' + (JS (Fmt $x.Date)) + ',"fs":' + (JS $e.fs) + ',"s":' + (JS $e.s) + ',"p":' + (JS $e.p) + ',"c":"' + (Get-Category $e) + '","r":[' + $rel + ']}')
}

# ---------- заходи: лише перевірені вручну з events.json і лише найближчі ----------
$evRows = New-Object System.Collections.ArrayList
$evPath = Join-Path $Root 'events.json'
if (Test-Path $evPath) {
    try {
        foreach ($m in @((Get-Content -Raw -Encoding UTF8 $evPath | ConvertFrom-Json).events)) {
            if (-not $m.date -or -not $m.title) { continue }
            $start = [datetime]::ParseExact($m.date, 'yyyy-MM-dd', $Inv)
            $end = if ($m.end) { [datetime]::ParseExact($m.end, 'yyyy-MM-dd', $Inv) } else { $start }
            if ($end -lt $today -or $start -gt $today.AddDays([int]$cfg.eventsAheadDays)) { continue }
            $ids = @($m.committees | Where-Object { $_ })
            $rel = @(for ($ci = 0; $ci -lt $comms.Count; $ci++) { if ($ids.Count -eq 0 -or $ids -contains $comms[$ci].Id) { $ci } }) -join ','
            $place = (@($m.organizer, $m.place) | Where-Object { $_ }) -join ', '
            [void]$evRows.Add('{"t":' + (JS $m.title) + ',"u":' + (JS $m.url) + ',"d":' + (JS $start.ToString('yyyy-MM-dd')) + ',"e":' + (JS $end.ToString('yyyy-MM-dd')) + ',"p":' + (JS $place) + ',"r":[' + $rel + ']}')
        }
    } catch { $errors += "events.json: $($_.Exception.Message)"; Write-Log "events.json — ПОМИЛКА: $($_.Exception.Message)" }
}

$cRows = @($cfg.committees | ForEach-Object { '{"id":' + (JS $_.id) + ',"name":' + (JS $_.name) + ',"short":' + (JS $_.short) + ',"url":' + (JS $_.url) + '}' })
$errJs = @($errors | ForEach-Object { JS $_ }) -join ','
$dataJs = "window.PORTAL = {`n""title"":" + (JS $cfg.portalTitle) + ",`n""generated"":" + (JS $nowS) + ",`n""windowDays"":" + [int]$cfg.windowDays + ",`n""errors"":[" + $errJs + "],`n""committees"":[`n" + ($cRows -join ",`n") + "],`n""events"":[" + ($evRows -join ",`n") + "],`n""items"":[`n" + ($rows -join ",`n") + "`n]};`n"
[IO.File]::WriteAllText((Join-Path $Root 'data.js'), $dataJs, (New-Object Text.UTF8Encoding $false))

$secs = [int]((Get-Date) - $started).TotalSeconds
Write-Log ("Готово за {0} с: у базі {1} (+{2}), на сайті {3}, заходів {4}. По комітетах: {5}" -f $secs, $store.Count, $added, $rows.Count, $evRows.Count, (($perCommittee.Keys | Sort-Object | ForEach-Object { "$_=$($perCommittee[$_])" }) -join ', '))
if ($errors) { Write-Log ("Помилки: " + ($errors -join ' | ')) }
if ($Open) { Start-Process (Join-Path $Root 'index.html') }