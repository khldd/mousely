# Generates the Mousely launcher artwork.
#
# Two images are produced, because Android wants both:
#   icon.png            - the whole icon, gradient plate and all, for legacy
#                         launchers and as the square source.
#   icon_foreground.png - just the glyph on transparency, for adaptive icons.
#                         Its artwork sits well inside the middle two-thirds,
#                         since that is all a circular or squircle mask keeps.
#
# The mark matches the one drawn in the app itself: a white mouse outline on
# the same blue gradient used for the accent colour.

Add-Type -AssemblyName System.Drawing

$outDir = Join-Path (Split-Path -Parent $PSScriptRoot) "app_android\assets\icon"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$size = 1024

function New-RoundedRectPath {
    param([single]$x, [single]$y, [single]$w, [single]$h, [single]$r)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $path.AddArc($x, $y, $d, $d, 180, 90)
    $path.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $path.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $path.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

# Draws the mouse: a capsule body with a short scroll-wheel stroke near the top.
function Draw-Mouse {
    param($g, [single]$cx, [single]$cy, [single]$box)

    $bodyW = $box * 0.58
    $bodyH = $box * 0.88
    $stroke = $box * 0.088

    $x = $cx - $bodyW / 2
    $y = $cy - $bodyH / 2

    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), $stroke
    $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

    $body = New-RoundedRectPath $x $y $bodyW $bodyH ($bodyW / 2)
    $g.DrawPath($pen, $body)
    $body.Dispose()

    # Scroll wheel, a vertical stroke in the upper third of the body.
    $wheelTop = $y + $bodyH * 0.16
    $wheelBottom = $y + $bodyH * 0.34
    $wheelPen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ($stroke * 0.92)
    $wheelPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $wheelPen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawLine($wheelPen, $cx, $wheelTop, $cx, $wheelBottom)

    $pen.Dispose()
    $wheelPen.Dispose()
}

function New-Canvas {
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    return @($bmp, $g)
}

# --- full icon ---------------------------------------------------------------
$c = New-Canvas
$bmp = $c[0]; $g = $c[1]
$g.Clear([System.Drawing.Color]::Transparent)

$rect = New-Object System.Drawing.Rectangle 0, 0, $size, $size
$brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    $rect,
    [System.Drawing.Color]::FromArgb(255, 108, 140, 255),
    [System.Drawing.Color]::FromArgb(255, 76, 104, 216),
    45.0)

$plate = New-RoundedRectPath 0 0 $size $size ($size * 0.22)
$g.FillPath($brush, $plate)
$plate.Dispose()

Draw-Mouse $g ($size / 2) ($size / 2) ($size * 0.50)

$bmp.Save("$outDir\icon.png", [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose(); $brush.Dispose()
Write-Output "wrote icon.png"

# --- adaptive foreground -----------------------------------------------------
# Sized by compositing it against the mask rather than by arithmetic. Reasoning
# from the documented inset and safe zone predicted 0.61, which rendered at
# about 87% of the visible circle — nearly touching the edge. Measured from the
# composite, 0.44 lands the glyph at roughly 62% of what the launcher shows,
# which is where a launcher icon wants to sit.
$c = New-Canvas
$bmp = $c[0]; $g = $c[1]
$g.Clear([System.Drawing.Color]::Transparent)

Draw-Mouse $g ($size / 2) ($size / 2) ($size * 0.44)

$bmp.Save("$outDir\icon_foreground.png", [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Output "wrote icon_foreground.png"

Get-ChildItem $outDir | Select-Object Name, Length | Format-Table -AutoSize | Out-String
