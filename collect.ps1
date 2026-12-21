# Збирач даних для порталу «Моніторинг для комітетів АУБ»
# Джерела: НБУ (нормативні акти + новини/обговорення), Верховна Рада (новини + новини комітетів),
#          Кабмін (RSS), Google News (тематичні запити кожного комітету + запити про події/форуми).
# Результат: data.js (його читає index.html), store.json (накопичувальна база), log.txt
# Запуск:  powershell -ExecutionPolicy Bypass -File collect.ps1 [-NoGoogle] [-Open]

param(
    [switch]$NoGoogle,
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
    $m = [regex]::Match($s, '(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2})')
    if (-not $m.Success) { return $null }
    try {
        $utc = [datetime]::ParseExact(("{0} {1} {2} {3}:{4}" -f $m.Groups[1].Value.PadLeft(2,'0'), $m.Groups[2].Value, $m.Groups[3].Value, $m.Groups[4].Value, $m.Groups[5].Value), 'dd MMM yyyy HH:mm', $Inv)
        if ($s -match 'GMT|\+0000|UTC') { return $utc.ToLocalTime() }
        return $utc
    } catch { return $null }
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
    foreach ($q in $cfg.eventsQueries) { [void]$queries.Add(@($q, 'events-query')) }
    $n = 0
    foreach ($pair in $queries) {
        $q = $pair[0]; $n++
        $days = if ($pair[1] -eq 'events-query') { 60 } else { $cfg.googleNewsDays }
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
$collectors = [ordered]@{ 'НБУ: нормативні акти' = 'Get-NbuActs'; 'НБУ: новини' = 'Get-NbuNews'; 'Верховна Рада' = 'Get-Rada'; 'Кабмін' = 'Get-Kmu'; 'АУБ' = 'Get-Aub'; 'Google News' = 'Get-GoogleNews' }
foreach ($k in $collectors.Keys) {
    if ($NoGoogle -and $k -eq 'Google News') { continue }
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
        if ($e.s -eq 'Медіа' -and $r.Source -ne 'Медіа') { $e.s = $r.Source; $e.p = $r.Publisher; $e.u = $r.Url; $e.k = $r.Kind }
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

# ---------- категорії та релевантність ----------
# ---------- категорії та релевантність ----------
$opts = [Text.RegularExpressions.RegexOptions]'IgnoreCase, Compiled'
$reEvents = New-Object Regex ('форум\w*|конференц\w*|кругл\w* стол\w*|кругл\w* стіл|вебінар\w*|саміт\w*|семінар\w*|воркшоп\w*|панельн\w* дискус\w*|засіданн\w*|Fintech Awards|хакатон\w*|\bFinTech Week\b|summit|conference|forum'), $opts
$reAnnounce = New-Object Regex ('відбуд\w*|запрошу\w*|реєстрац\w*|анонс\w*|пройде|пройдуть|стартує|стартують|планує\w* провести|проведе\w*|проводитиме|збер\w* учасник\w*|оголош\w* (набір|прийом)|відкрит\w* реєстрац\w*|save the date'), $opts
$reDiscuss = New-Object Regex ('обговорен\w*|обговорю\w*|громадськ\w* обговор\w*|консультац\w*|проєкт\w* (постанов|положен|змін|закон|рішен|нормативн)\w*|проект\w* (постанов|положен|змін|закон)\w*|пропозиц\w* до проєкт\w*|для обговорення'), $opts
$reLaw = New-Object Regex ('законопроєкт\w*|законопроект\w*|\bзакон\w*|Верховн\w* Рад\w*|\bВРУ\b|парламент\w*|депутат\w*|комітет\w* ВР|постанов\w* (Кабмін|КМУ|уряд)\w*|Кабмін\w*|уряд\w* ухвал\w*'), $opts
$reSector = New-Object Regex ($cfg.sectorPattern, $opts)
$reTrusted = New-Object Regex ($cfg.trustedPublishers, $opts)
$reBlocked = New-Object Regex ($cfg.blockedPublishers, $opts)
$mediaMin = [int]$cfg.mediaMinScore
$exclude = @($cfg.excludePatterns | ForEach-Object { New-Object Regex ($_, $opts) })
$mediaExclude = @($cfg.mediaExcludePatterns | Where-Object { $_ } | ForEach-Object { New-Object Regex ($_, $opts) })

# дата заходу з заголовка: «24 грудня», «12–13 лютого 2027», «24.12.2026»
$reEvDate = New-Object Regex ('(?<!\d)(\d{1,2})(?:\s*[-–—]\s*\d{1,2})?\s+(січня|лютого|березня|квітня|травня|червня|липня|серпня|вересня|жовтня|листопада|грудня)(?:\s+(\d{4}))?'), $opts
$reEvDate2 = New-Object Regex ('(?<!\d)(\d{1,2})\.(\d{1,2})\.(20\d{2})(?!\d)')
$today = $now.Date
function Get-EventDate([string]$title, $pub) {
    $base = if ($pub) { $pub.Date } else { $today }
    $m = $reEvDate.Match($title)
    if ($m.Success) {
        $mon = Get-UaMonth $m.Groups[2].Value
        $y = if ($m.Groups[3].Success) { [int]$m.Groups[3].Value } else { $base.Year }
        try { $dt = Get-Date -Year $y -Month $mon -Day ([int]$m.Groups[1].Value) -Hour 0 -Minute 0 -Second 0 -Millisecond 0 } catch { return $null }
        if (-not $m.Groups[3].Success -and $dt -lt $base.AddDays(-14)) { $dt = $dt.AddYears(1) }
        return $dt.Date
    }
    $m = $reEvDate2.Match($title)
    if ($m.Success) { try { return (Get-Date -Year ([int]$m.Groups[3].Value) -Month ([int]$m.Groups[2].Value) -Day ([int]$m.Groups[1].Value)).Date } catch { return $null } }
    return $null
}

# Заходи: анонс (майбутня дата в заголовку або слова «відбудеться», «реєстрація»…), а не згадка про подію, що вже минула
function Get-EventInfo($e, $pub) {
    if (-not $reEvents.IsMatch($e.t)) { return $null }
    $ev = Get-EventDate $e.t $pub
    if ($ev) {
        if ($ev -ge $today -and $ev -le $today.AddDays(365)) { return @{ ev = $ev.ToString('yyyy-MM-dd'); up = $true } }
        if ($pub -and $ev -ge $pub.Date) { return @{ ev = $ev.ToString('yyyy-MM-dd'); up = $false } }  # анонс, захід уже відбувся
        return $null
    }
    # анонс без дати в заголовку — актуальний 14 днів від публікації
    if ($reAnnounce.IsMatch($e.t) -and $pub -and $pub -ge $today.AddDays(-14)) { return @{ ev = ''; up = $true } }
    return $null
}

function Get-Category($e, $evInfo) {
    $t = "$($e.t) $($e.g)"
    if ($e.k -eq 'nbu-act') { return 'acts' }
    if ($e.k -eq 'nbu-discussion') { return 'discussion' }
    if ($evInfo) { return 'events' }
    if ($reDiscuss.IsMatch($t)) { return 'discussion' }
    if ($e.k -eq 'aub') { return 'aub' }
    if ($e.k -eq 'rada' -or $e.k -eq 'kmu') { return 'law' }
    if ($reLaw.IsMatch($t)) { return 'law' }
    if ($e.k -like 'nbu*') { return 'nbu' }
    return 'media'
}

$comms = @()
foreach ($c in $cfg.committees) {
    $kw = @($c.keywords | ForEach-Object { [pscustomobject]@{ L=$_.label; R=(New-Object Regex ($_.pattern, $opts)); W=[int]$_.weight } })
    $tagRe = if ($c.nbuTags) { New-Object Regex ($c.nbuTags, $opts) } else { $null }
    $min = if ($c.minScore) { [int]$c.minScore } else { [int]$cfg.defaultMinScore }
    $comms += [pscustomobject]@{ Id=$c.id; Kw=$kw; TagRe=$tagRe; Min=$min }
}

$windowCut = $now.AddDays(-[int]$cfg.windowDays)
$sbI = New-Object Text.StringBuilder
$nItems = 0; $nDropped = 0; $nEvents = 0
$perCommittee = @{}
foreach ($c in $comms) { $perCommittee[$c.Id] = 0 }
foreach ($key in $store.Keys) {
    $e = $store[$key]
    $d = ParseD $e.d
    $fsd = ParseD $e.fs
    $ref = if ($d) { $d } else { $fsd }
    $old = ($ref -lt $windowCut)
    if ($old -and -not $reEvents.IsMatch($e.t)) { continue }
    $text = "$($e.t) $($e.g)"
    $skip = $false
    foreach ($x in $exclude) { if ($x.IsMatch($text)) { $skip = $true; break } }
    if ($skip) { $nDropped++; continue }
    $isMedia = ($e.s -eq 'Медіа')
    $bonus = 0
    if ($isMedia) {
        # медіа: лише про фінансовий сектор, без місцевих/нерелевантних видань
        if (-not $reSector.IsMatch($e.t)) { $nDropped++; continue }
        if ($e.p -and $reBlocked.IsMatch($e.p)) { $nDropped++; continue }
        $mx = $false
        if (-not $reEvents.IsMatch($e.t)) { foreach ($x in $mediaExclude) { if ($x.IsMatch($e.t)) { $mx = $true; break } } }
        if ($mx) { $nDropped++; continue }
        if ($e.p -and $reTrusted.IsMatch($e.p)) { $bonus = 2 }
    }
    if ($e.k -eq 'aub') { $bonus = 3 }
    $evInfo = Get-EventInfo $e $d
    if ($evInfo -and $isMedia -and -not $evInfo.up -and $evInfo.ev -and ([datetime]$evInfo.ev) -lt $today.AddDays(-3)) { $evInfo = $null }
    if ($old -and -not ($evInfo -and $evInfo.up -and $evInfo.ev)) { continue }
    $cat = Get-Category $e $evInfo
    $rel = New-Object System.Collections.ArrayList
    for ($ci = 0; $ci -lt $comms.Count; $ci++) {
        $c = $comms[$ci]
        $score = $bonus; $labels = @()
        foreach ($k in $c.Kw) { if ($k.R.IsMatch($text)) { $score += $k.W; if ($k.W -gt 1) { $labels += $k.L } } }
        if ($c.TagRe -and $e.g -and $c.TagRe.IsMatch($e.g)) { $score += 3; $labels += 'тег НБУ' }
        $thr = if ($isMedia -and $cat -ne 'events') { [Math]::Max($c.Min, $mediaMin) } else { $c.Min }
        if ($score -ge $thr -and $labels.Count -gt 0) {
            [void]$rel.Add('[' + $ci + ',' + $score + ',' + (JS ($labels -join '; ')) + ']')
            $perCommittee[$c.Id]++
        }
    }
    $isEvent = ($cat -eq 'events')
    # новини АУБ і заходи фінсектору показуємо, навіть якщо не прив'язані до конкретного комітету
    if ($rel.Count -eq 0 -and -not $isEvent -and $e.k -ne 'aub') { continue }
    if ($isEvent) { $nEvents++ }
    $evJs = if ($evInfo) { ',"ev":' + (JS $evInfo.ev) + ',"up":' + $(if ($evInfo.up) { 'true' } else { 'false' }) } else { '' }
    if ($nItems -gt 0) { [void]$sbI.Append(",`n") }
    [void]$sbI.Append('{"t":' + (JS $e.t) + ',"u":' + (JS $e.u) + ',"d":' + (JS $e.d) + ',"fs":' + (JS $e.fs) + ',"s":' + (JS $e.s) + ',"p":' + (JS $e.p) + ',"c":"' + $cat + '"' + $evJs + ',"r":[' + ($rel -join ',') + ']}')
    $nItems++
}

# ---------- календар заходів, який ведуть вручну (events.json) ----------
$evPath = Join-Path $Root 'events.json'
if (Test-Path $evPath) {
    try {
        $manual = Get-Content -Raw -Encoding UTF8 $evPath | ConvertFrom-Json
        foreach ($m in @($manual.events)) {
            if (-not $m.date -or -not $m.title) { continue }
            $start = [datetime]::ParseExact($m.date, 'yyyy-MM-dd', $Inv)
            $end = if ($m.end) { [datetime]::ParseExact($m.end, 'yyyy-MM-dd', $Inv) } else { $start }
            if ($end -lt $today.AddDays(-1)) { continue }
            $ids = @($m.committees | Where-Object { $_ })
            $rel = @()
            for ($ci = 0; $ci -lt $comms.Count; $ci++) {
                if ($ids.Count -eq 0 -or $ids -contains $comms[$ci].Id) { $rel += '[' + $ci + ',20,"календар заходів"]' }
            }
            $place = (@($m.organizer, $m.place) | Where-Object { $_ }) -join ' · '
            $addedS = if ($m.added) { $m.added + 'T09:00' } else { '' }
            if ($nItems -gt 0) { [void]$sbI.Append(",`n") }
            [void]$sbI.Append('{"t":' + (JS $m.title) + ',"u":' + (JS $m.url) + ',"d":' + (JS ($start.ToString('yyyy-MM-dd') + 'T00:00')) + ',"fs":' + (JS $addedS) + ',"s":"Календар заходів","p":' + (JS $place) + ',"c":"events","ev":' + (JS $start.ToString('yyyy-MM-dd')) + ',"ee":' + (JS $(if ($m.end) { $m.end } else { '' })) + ',"up":true,"manual":true,"r":[' + ($rel -join ',') + ']}')
            $nItems++; $nEvents++
        }
    } catch { $errors += "events.json: $($_.Exception.Message)"; Write-Log "events.json — ПОМИЛКА: $($_.Exception.Message)" }
}
Write-Log "Відсіяно як нецікаве: $nDropped; заходів: $nEvents"
$sbC = New-Object Text.StringBuilder
$i = 0
foreach ($c in $cfg.committees) {
    if ($i -gt 0) { [void]$sbC.Append(',') }
    [void]$sbC.Append('{"id":' + (JS $c.id) + ',"name":' + (JS $c.name) + ',"short":' + (JS $c.short) + ',"created":' + (JS $c.created) + '}')
    $i++
}
$errJs = ($errors | ForEach-Object { JS $_ }) -join ','
$dataJs = "window.PORTAL = {`n""title"":" + (JS $cfg.portalTitle) + ",`n""generated"":" + (JS $nowS) + ",`n""windowDays"":" + [int]$cfg.windowDays + ",`n""errors"":[" + $errJs + "],`n""committees"":[" + $sbC.ToString() + "],`n""items"":[`n" + $sbI.ToString() + "`n]};`n"
[IO.File]::WriteAllText((Join-Path $Root 'data.js'), $dataJs, (New-Object Text.UTF8Encoding $false))

$secs = [int]((Get-Date) - $started).TotalSeconds
Write-Log ("Готово за {0} с: у базі {1} записів (+{2} нових), на сайті {3}. По комітетах: {4}" -f $secs, $store.Count, $added, $nItems, (($perCommittee.Keys | Sort-Object | ForEach-Object { "$_=$($perCommittee[$_])" }) -join ', '))
if ($errors) { Write-Log ("Помилки: " + ($errors -join ' | ')) }
if ($Open) { Start-Process (Join-Path $Root 'index.html') }
