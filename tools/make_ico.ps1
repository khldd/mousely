# Builds windows/runner/resources/app_icon.ico from the same artwork the phone
# uses, so the host stops shipping the Flutter logo in the taskbar.
#
# System.Drawing's Icon.Save writes a single low-colour image, which looks
# terrible at large sizes, so the file is assembled by hand. Vista and later
# accept PNG-compressed entries inside an ICO, which keeps the 256px frame from
# bloating the file.

Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root "app_android\assets\icon\icon.png"
$target = Join-Path $root "host_windows\windows\runner\resources\app_icon.ico"
$sizes = @(16, 24, 32, 48, 64, 128, 256)

$original = [System.Drawing.Image]::FromFile($source)

$frames = @()
foreach ($s in $sizes) {
    $bmp = New-Object System.Drawing.Bitmap $s, $s
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.DrawImage($original, 0, 0, $s, $s)
    $g.Dispose()

    $stream = New-Object System.IO.MemoryStream
    $bmp.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
    $frames += , @{ Size = $s; Bytes = $stream.ToArray() }
    $stream.Dispose(); $bmp.Dispose()
}
$original.Dispose()

$out = New-Object System.IO.MemoryStream
$writer = New-Object System.IO.BinaryWriter($out)

# ICONDIR
$writer.Write([UInt16]0)                 # reserved
$writer.Write([UInt16]1)                 # type: icon
$writer.Write([UInt16]$frames.Count)

# Image data begins after the directory.
$offset = 6 + (16 * $frames.Count)

foreach ($f in $frames) {
    # 0 encodes 256 in a single byte.
    $dim = if ($f.Size -ge 256) { 0 } else { $f.Size }
    $writer.Write([Byte]$dim)            # width
    $writer.Write([Byte]$dim)            # height
    $writer.Write([Byte]0)               # palette entries
    $writer.Write([Byte]0)               # reserved
    $writer.Write([UInt16]1)             # colour planes
    $writer.Write([UInt16]32)            # bits per pixel
    $writer.Write([UInt32]$f.Bytes.Length)
    $writer.Write([UInt32]$offset)
    $offset += $f.Bytes.Length
}

foreach ($f in $frames) { $writer.Write($f.Bytes) }

$writer.Flush()
[System.IO.File]::WriteAllBytes($target, $out.ToArray())
$writer.Dispose(); $out.Dispose()

$info = Get-Item $target
Write-Output ("wrote {0} ({1} frames, {2} KB)" -f $info.Name, $frames.Count, [math]::Round($info.Length / 1KB, 1))
