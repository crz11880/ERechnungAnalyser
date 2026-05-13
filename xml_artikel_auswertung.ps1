param(
    [Parameter(Mandatory = $false)]
    [string]$InputDir = '',

    [Parameter(Mandatory = $false)]
    [string]$OutputDir = '',

    [Parameter(Mandatory = $false)]
    [string]$OutputCsv = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Normalize-Text {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    return (($Text -replace '\s+', ' ').Trim())
}

function Parse-Decimal {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return [decimal]0 }

    $clean = ($Raw.Trim() -replace '[^0-9,\.-]', '')
    if ([string]::IsNullOrWhiteSpace($clean)) { return [decimal]0 }

    if ($clean.Contains(',') -and $clean.Contains('.')) {
        if ($clean.LastIndexOf(',') -gt $clean.LastIndexOf('.')) {
            $clean = $clean.Replace('.', '').Replace(',', '.')
        } else {
            $clean = $clean.Replace(',', '')
        }
    } elseif ($clean.Contains(',')) {
        $clean = $clean.Replace(',', '.')
    }

    $parsed = [decimal]0
    if ([decimal]::TryParse($clean, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        return $parsed
    }

    return [decimal]0
}

function Get-FirstNodeInnerText {
    param(
        [System.Xml.XmlNode]$ContextNode,
        [string[]]$LocalNames
    )

    foreach ($name in $LocalNames) {
        $node = $ContextNode.SelectSingleNode(".//*[local-name()='$name'][1]")
        if ($null -ne $node) {
            $val = Normalize-Text $node.InnerText
            if (-not [string]::IsNullOrWhiteSpace($val)) {
                return $val
            }
        }
    }

    return ''
}

function Show-InputBox {
    param(
        [string]$Title,
        [string]$Prompt,
        [string]$Default = ''
    )
    Add-Type -AssemblyName System.Windows.Forms | Out-Null
    Add-Type -AssemblyName System.Drawing      | Out-Null

    $form              = New-Object System.Windows.Forms.Form
    $form.Text         = $Title
    $form.Size         = New-Object System.Drawing.Size(600, 160)
    $form.StartPosition= 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox  = $false
    $form.MinimizeBox  = $false
    $form.TopMost      = $true

    $lbl               = New-Object System.Windows.Forms.Label
    $lbl.Text          = $Prompt
    $lbl.Location      = New-Object System.Drawing.Point(12, 12)
    $lbl.Size          = New-Object System.Drawing.Size(570, 20)
    $form.Controls.Add($lbl)

    $txt               = New-Object System.Windows.Forms.TextBox
    $txt.Text          = $Default
    $txt.Location      = New-Object System.Drawing.Point(12, 38)
    $txt.Size          = New-Object System.Drawing.Size(562, 24)
    $txt.Add_KeyDown({
        if ($_.KeyCode -eq 'Return') { $form.DialogResult = 'OK'; $form.Close() }
    })
    $form.Controls.Add($txt)

    $ok                = New-Object System.Windows.Forms.Button
    $ok.Text           = 'OK'
    $ok.Location       = New-Object System.Drawing.Point(414, 76)
    $ok.Size           = New-Object System.Drawing.Size(75, 26)
    $ok.DialogResult   = 'OK'
    $form.AcceptButton = $ok
    $form.Controls.Add($ok)

    $cancel            = New-Object System.Windows.Forms.Button
    $cancel.Text       = 'Abbrechen'
    $cancel.Location   = New-Object System.Drawing.Point(499, 76)
    $cancel.Size       = New-Object System.Drawing.Size(88, 26)
    $cancel.DialogResult = 'Cancel'
    $form.CancelButton = $cancel
    $form.Controls.Add($cancel)

    $form.Add_Shown({ $txt.SelectAll(); $txt.Focus() })
    $result = $form.ShowDialog()

    if ($result -eq 'OK') { return $txt.Text.Trim() }
    return $null
}

if ([string]::IsNullOrWhiteSpace($InputDir)) {
    $InputDir = Show-InputBox -Title 'XML Artikel Auswertung' `
        -Prompt 'Quellordner mit XML-Dateien (Netzwerkpfad möglich, z.B. \\server\freigabe\2025):'
    if ($null -eq $InputDir) { exit 0 }
}

if ([string]::IsNullOrWhiteSpace($OutputCsv)) {
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = Show-InputBox -Title 'XML Artikel Auswertung' `
            -Prompt 'Zielordner für CSV (leer lassen = Desktop):' `
            -Default "$env:USERPROFILE\Desktop"
        if ($null -eq $OutputDir) { exit 0 }
    }
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = "$env:USERPROFILE\Desktop"
    }
    $stamp    = Get-Date -Format 'yyyyMMdd_HHmmss'
    $OutputCsv = Join-Path -Path $OutputDir -ChildPath "artikel_auswertung_$stamp.csv"
}

if (-not (Test-Path -LiteralPath $InputDir)) {
    [System.Windows.Forms.MessageBox]::Show("Quellordner nicht gefunden:`n$InputDir", 'Fehler', 'OK', 'Error') | Out-Null
    exit 1
}

$files = @(Get-ChildItem -LiteralPath $InputDir -Filter '*.xml' -Recurse -File)
if ($files.Count -eq 0) {
    [System.Windows.Forms.MessageBox]::Show("Keine XML-Dateien gefunden unter:`n$InputDir", 'Fehler', 'OK', 'Error') | Out-Null
    exit 1
}

# --- Fortschrittsfenster aufbauen ---
Add-Type -AssemblyName System.Windows.Forms | Out-Null
Add-Type -AssemblyName System.Drawing      | Out-Null

$progForm               = New-Object System.Windows.Forms.Form
$progForm.Text          = 'XML Artikel Auswertung'
$progForm.Size          = New-Object System.Drawing.Size(560, 130)
$progForm.StartPosition = 'CenterScreen'
$progForm.FormBorderStyle = 'FixedDialog'
$progForm.MaximizeBox   = $false
$progForm.MinimizeBox   = $false
$progForm.ControlBox    = $false
$progForm.TopMost       = $true

$progLabel              = New-Object System.Windows.Forms.Label
$progLabel.Location     = New-Object System.Drawing.Point(12, 12)
$progLabel.Size         = New-Object System.Drawing.Size(524, 20)
$progLabel.Text         = 'Lese XML-Dateien...'
$progForm.Controls.Add($progLabel)

$progBar                = New-Object System.Windows.Forms.ProgressBar
$progBar.Location       = New-Object System.Drawing.Point(12, 38)
$progBar.Size           = New-Object System.Drawing.Size(524, 24)
$progBar.Minimum        = 0
$progBar.Maximum        = 100
$progBar.Style          = 'Continuous'
$progForm.Controls.Add($progBar)

$progCounter            = New-Object System.Windows.Forms.Label
$progCounter.Location   = New-Object System.Drawing.Point(12, 68)
$progCounter.Size       = New-Object System.Drawing.Size(524, 18)
$progCounter.Text       = ''
$progForm.Controls.Add($progCounter)

$progForm.Show()
$progForm.Refresh()

$agg = @{}
$totalFiles = $files.Count
$fileIndex  = 0

foreach ($file in $files) {
    $fileIndex++
    $pct = [int](($fileIndex / $totalFiles) * 100)
    $progBar.Value        = $pct
    $progLabel.Text       = $file.Name
    $progCounter.Text     = "Datei $fileIndex von $totalFiles  ($pct %)"
    $progForm.Refresh()
    [System.Windows.Forms.Application]::DoEvents()

    try {
        [xml]$doc = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    } catch {
        Write-Warning "Ueberspringe ungueltige XML-Datei: $($file.FullName)"
        continue
    }

    $supplier = Get-FirstNodeInnerText -ContextNode $doc -LocalNames @(
        'UrsprungsLieferantenbezeichnung','Lieferant','Lieferantenname',
        'SellerTradeParty','AccountingSupplierParty','SellerParty','VendorParty','Name','RegistrationName'
    )

    if ([string]::IsNullOrWhiteSpace($supplier)) { $supplier = 'Unbekannt' }

    $lineNodes = @()
    $lineNodes += @($doc.SelectNodes("//*[local-name()='InvoiceLine']"))
    $lineNodes += @($doc.SelectNodes("//*[local-name()='CreditNoteLine']"))
    $lineNodes += @($doc.SelectNodes("//*[local-name()='IncludedSupplyChainTradeLineItem']"))
    $lineNodes += @($doc.SelectNodes("//*[local-name()='Rechnungsposition']"))
    $lineNodes += @($doc.SelectNodes("//*[local-name()='Position']"))

    if ($lineNodes.Count -eq 0) {
        continue
    }

    foreach ($line in $lineNodes) {
        $article = Get-FirstNodeInnerText -ContextNode $line -LocalNames @(
            'Artikelnummer','ArtikelNr','Artikel','SellersAssignedID','BuyersAssignedID','ID','ItemID','PartNumber','GlobalID'
        )
        $atn = Get-FirstNodeInnerText -ContextNode $line -LocalNames @('ATN','GlobalID','GTIN','EANID','SKU','Artikelnummer')
        $desc = Get-FirstNodeInnerText -ContextNode $line -LocalNames @(
            'Artikelbeschreibung','Bezeichnung','Name','Description','SpecifiedTradeProduct','ItemName'
        )

        if ([string]::IsNullOrWhiteSpace($article)) {
            if (-not [string]::IsNullOrWhiteSpace($atn)) {
                $article = $atn
            } elseif (-not [string]::IsNullOrWhiteSpace($desc)) {
                $article = $desc
            } else {
                $article = '(ohne Artikel)'
            }
        }

        $qtyRaw = Get-FirstNodeInnerText -ContextNode $line -LocalNames @(
            'Menge','Stueckzahl','Anzahl','InvoicedQuantity','BilledQuantity','Quantity','BasisQuantity','BaseQuantity'
        )
        $qty = Parse-Decimal $qtyRaw
        if ($qty -eq 0) { $qty = [decimal]1 }

        $totalRaw = Get-FirstNodeInnerText -ContextNode $line -LocalNames @(
            'GesamtpreismitRabatt','Gesamtpreis','LineExtensionAmount','LineTotalAmount','TotalAmount','Amount'
        )
        $total = Parse-Decimal $totalRaw

        if ($total -eq 0) {
            $unitRaw = Get-FirstNodeInnerText -ContextNode $line -LocalNames @(
                'EinzelpreismitRabatt','EinzelpreisohneRabatt','Einzelpreis',
                'PriceAmount','NetPriceProductTradePrice','GrossPriceProductTradePrice','ChargeAmount'
            )
            $unit = Parse-Decimal $unitRaw
            if ($unit -gt 0) {
                $total = $unit * $qty
            }
        }

        $key = "{0}|{1}|{2}|{3}" -f $supplier, $article, $atn, $desc

        if (-not $agg.ContainsKey($key)) {
            $agg[$key] = [PSCustomObject]@{
                Lieferant   = $supplier
                Artikel     = $article
                Stueckzahl  = [decimal]0
                ATN         = $atn
                Beschreibung= $desc
                Gesamtpreis = [decimal]0
            }
        }

        $agg[$key].Stueckzahl += $qty
        $agg[$key].Gesamtpreis += $total
    }
}

$result = $agg.Values |
    Sort-Object Lieferant, Artikel, ATN, Beschreibung |
    ForEach-Object {
        [PSCustomObject]@{
            Lieferant    = $_.Lieferant
            Artikel      = $_.Artikel
            Stueckzahl   = ([string][decimal]$_.Stueckzahl).Replace(',', '.')
            ATN          = $_.ATN
            Beschreibung = $_.Beschreibung
            Gesamtpreis  = ([string]([decimal]::Round([decimal]$_.Gesamtpreis, 2))).Replace(',', '.')
        }
    }

$outputDir = Split-Path -Path $OutputCsv -Parent
if (-not [string]::IsNullOrWhiteSpace($outputDir) -and -not (Test-Path -LiteralPath $outputDir)) {
    New-Item -Path $outputDir -ItemType Directory -Force | Out-Null
}

$progBar.Value    = 100
$progLabel.Text   = 'Schreibe CSV...'
$progCounter.Text = 'Fertig'
$progForm.Refresh()

$outputDir2 = Split-Path -Path $OutputCsv -Parent
if (-not [string]::IsNullOrWhiteSpace($outputDir2) -and -not (Test-Path -LiteralPath $outputDir2)) {
    New-Item -Path $outputDir2 -ItemType Directory -Force | Out-Null
}

$result | Export-Csv -LiteralPath $OutputCsv -Delimiter ';' -NoTypeInformation -Encoding UTF8

$progForm.Close()

[System.Windows.Forms.MessageBox]::Show(
    "Auswertung abgeschlossen.`n`nDateien verarbeitet: $($files.Count)`nPositionen (aggregiert): $(@($result).Count)`n`nCSV gespeichert unter:`n$OutputCsv",
    'XML Artikel Auswertung', 'OK', 'Information') | Out-Null
