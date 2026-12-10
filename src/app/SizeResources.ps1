#requires -Version 5.1
# Keep the chosen original bitmap, hotspot, AND/XOR planes, and timing.
function Get-LianSingleSizeCursor {
    param([byte[]]$Bytes,[int]$Start,[int]$Length,[int]$Size)
    if ($Start -lt 0 -or $Length -lt 22 -or [int64]$Start+$Length -gt $Bytes.LongLength -or
        [BitConverter]::ToUInt16($Bytes,$Start) -ne 0 -or [BitConverter]::ToUInt16($Bytes,$Start+2) -ne 2) {
        throw 'Invalid CUR header.'
    }
    $count=[BitConverter]::ToUInt16($Bytes,$Start+4)
    $directoryEnd=6+16*$count
    if ($directoryEnd -gt $Length) {throw 'Truncated CUR directory.'}
    for ($i=0;$i -lt $count;$i++) {
        $entry=$Start+6+16*$i
        $encoded=$Size % 256
        if ($Bytes[$entry] -ne $encoded -or $Bytes[$entry+1] -ne $encoded) {continue}
        $n=[BitConverter]::ToUInt32($Bytes,$entry+8)
        $p=[BitConverter]::ToUInt32($Bytes,$entry+12)
        if ($n -lt 1 -or $p -lt $directoryEnd -or [int64]$n+$p -gt $Length) {throw 'Invalid CUR bitmap extent.'}
        $result=[byte[]]::new(22+[int]$n)
        [Array]::Copy($Bytes,$Start,$result,0,4)
        $result[4]=1
        [Array]::Copy($Bytes,$entry,$result,6,12)
        $result[18]=22
        [Array]::Copy($Bytes,$Start+[int]$p,$result,22,[int]$n)
        return ,$result
    }
    throw "Missing original cursor size: $Size"
}

function Copy-LianRiffChildren {
    param([byte[]]$Bytes,[int]$Start,[int]$End,[int]$Size,[IO.BinaryWriter]$Writer,[bool]$FrameList)
    for ($p=$Start;$p -lt $End;) {
        if ($p+8 -gt $End) {throw 'Truncated ANI chunk.'}
        $tag=[Text.Encoding]::ASCII.GetString($Bytes,$p,4)
        $n=[BitConverter]::ToUInt32($Bytes,$p+4)
        $data=$p+8
        $next=[int64]$data+$n+($n % 2)
        if ($next -gt $End) {throw 'Invalid ANI chunk length.'}
        if ($FrameList -and $tag -eq 'icon') {
            $frame=Get-LianSingleSizeCursor $Bytes $data ([int]$n) $Size
            $Writer.Write($Bytes,$p,4);$Writer.Write([uint32]$frame.Length)
            $Writer.Write([byte[]]$frame)
            if ($frame.Length % 2) {$Writer.Write([byte]0)}
        } elseif ($tag -eq 'LIST' -and $n -ge 4 -and [Text.Encoding]::ASCII.GetString($Bytes,$data,4) -eq 'fram') {
            $Writer.Write($Bytes,$p,4)
            $mark=$Writer.BaseStream.Position
            $Writer.Write([uint32]0);$Writer.Write($Bytes,$data,4)
            Copy-LianRiffChildren $Bytes ($data+4) ($data+[int]$n) $Size $Writer $true
            $endPos=$Writer.BaseStream.Position
            $Writer.BaseStream.Position=$mark
            $Writer.Write([uint32]($endPos-$mark-4))
            $Writer.BaseStream.Position=$endPos
        } else {
            $Writer.Write($Bytes,$p,[int]($next-$p))
        }
        $p=[int]$next
    }
}

function Test-LianEmbeddedSize([int]$Size) {
    return $Size -in 32,48,64,96,128,256
}

function Write-LianSizedCursor {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Destination,
          [Parameter(Mandatory)][ValidateRange(32,256)][int]$Size,
          [string]$ArchivePath = (Join-Path $PSScriptRoot 'CursorSizes.zip'))
    if (-not (Test-LianEmbeddedSize $Size)) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $file = [IO.Path]::GetFileName($Source)
        if ([IO.Path]::GetFileName([IO.Path]::GetDirectoryName($Source)) -eq 'Still') { $file = 'Still/' + $file }
        $archive = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
        try {
            $entry = $archive.GetEntry("$Size/$file")
            if ($null -eq $entry -or $entry.Length -le 0) { throw "Missing original cursor image: $Size/$file" }
            $inputStream = $entry.Open()
            try {
                $outputStream = [IO.File]::Create($Destination)
                try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
            } finally { $inputStream.Dispose() }
        } finally { $archive.Dispose() }
        return
    }
    $bytes=[IO.File]::ReadAllBytes($Source)
    if ($bytes.Length -ge 12 -and [Text.Encoding]::ASCII.GetString($bytes,0,4) -eq 'RIFF') {
        if ([Text.Encoding]::ASCII.GetString($bytes,8,4) -ne 'ACON' -or
            [int64][BitConverter]::ToUInt32($bytes,4)+8 -ne $bytes.LongLength) {throw 'Invalid ANI header.'}
        $stream=[IO.MemoryStream]::new()
        $writer=[IO.BinaryWriter]::new($stream)
        try {
            $writer.Write($bytes,0,12)
            Copy-LianRiffChildren $bytes 12 $bytes.Length $Size $writer $false
            $length=$stream.Length
            $stream.Position=4;$writer.Write([uint32]($length-8));$writer.Flush()
            [IO.File]::WriteAllBytes($Destination,$stream.ToArray())
        } finally {$writer.Dispose();$stream.Dispose()}
    } else {
        $result=Get-LianSingleSizeCursor $bytes 0 $bytes.Length $Size
        [IO.File]::WriteAllBytes($Destination,$result)
    }
}
