// Read-only ZIP reader.
//
// Takeout archives are large (2–50 GB parts), so this reader never loads a
// whole archive into memory: it parses the central directory (with ZIP64
// support) and inflates one entry at a time on demand. The archive file is
// only ever opened with FileMode.read, so it can't be modified.
//
// When the central directory is missing (a truncated download), it falls back
// to scanning local file headers from the start of the file, so whatever was
// downloaded is still usable.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'crc32.dart';

class ZipFormatException implements Exception {
  ZipFormatException(this.message);
  final String message;
  @override
  String toString() => 'ZipFormatException: $message';
}

class ZipEntry {
  ZipEntry({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.size,
    required this.crc32,
    required this.localHeaderOffset,
    required this.isDirectory,
    this.dataOffset,
  });

  final String name;
  final int method; // 0 = stored, 8 = deflate
  final int compressedSize;
  final int size;
  final int crc32;
  final int localHeaderOffset;
  final bool isDirectory;

  /// Offset of the entry data, known up front when found by a local scan.
  int? dataOffset;
}

class ZipReader {
  ZipReader._(this.path, this._raf, this.entries, this.recoveredFromScan);

  final String path;
  final RandomAccessFile _raf;
  final List<ZipEntry> entries;

  /// True when the central directory was missing and entries were found by
  /// scanning local headers (the archive is probably truncated).
  final bool recoveredFromScan;

  static Future<ZipReader> open(String path) async {
    final raf = await File(path).open(mode: FileMode.read);
    try {
      final length = await raf.length();
      List<ZipEntry>? entries;
      try {
        entries = await _readCentralDirectory(raf, length);
      } on ZipFormatException {
        entries = null;
      }
      if (entries != null) return ZipReader._(path, raf, entries, false);
      final scanned = await _scanLocalHeaders(raf, length);
      if (scanned.isEmpty) {
        throw ZipFormatException('Not a zip file, or it holds no readable entries');
      }
      return ZipReader._(path, raf, scanned, true);
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  Future<void> close() => _raf.close();

  Future<Uint8List> _readAt(int offset, int length) async {
    await _raf.setPosition(offset);
    final out = Uint8List(length);
    var read = 0;
    while (read < length) {
      final n = await _raf.readInto(out, read, length);
      if (n <= 0) throw ZipFormatException('Unexpected end of file');
      read += n;
    }
    return out;
  }

  Future<int> _dataOffset(ZipEntry e) async {
    if (e.dataOffset != null) return e.dataOffset!;
    final h = await _readAt(e.localHeaderOffset, 30);
    final bd = ByteData.sublistView(h);
    if (bd.getUint32(0, Endian.little) != 0x04034b50) {
      throw ZipFormatException('Bad local header for ${e.name}');
    }
    final nameLen = bd.getUint16(26, Endian.little);
    final extraLen = bd.getUint16(28, Endian.little);
    e.dataOffset = e.localHeaderOffset + 30 + nameLen + extraLen;
    return e.dataOffset!;
  }

  /// Reads and inflates one entry, checking its CRC-32.
  Future<Uint8List> read(ZipEntry e) async {
    if (e.isDirectory) return Uint8List(0);
    final off = await _dataOffset(e);
    final raw = await _readAt(off, e.compressedSize);
    Uint8List data;
    if (e.method == 0) {
      data = raw;
    } else if (e.method == 8) {
      data = Uint8List.fromList(ZLibDecoder(raw: true).convert(raw));
    } else {
      throw ZipFormatException('Unsupported compression method ${e.method} for ${e.name}');
    }
    if (data.length != e.size || Crc32.of(data) != e.crc32) {
      throw ZipFormatException('Corrupted entry ${e.name} (CRC or size mismatch)');
    }
    return data;
  }

  /// Streams one entry to [sink] in chunks (for large videos) without holding
  /// it in memory. Returns the number of bytes written.
  Future<int> copyTo(ZipEntry e, IOSink sink) async {
    final off = await _dataOffset(e);
    const chunk = 1 << 20;
    var remaining = e.compressedSize;
    var pos = off;
    var written = 0;
    final crc = Crc32();
    final RawZLibFilter? inflater =
        e.method == 8 ? RawZLibFilter.inflateFilter(raw: true) : null;
    if (e.method != 0 && e.method != 8) {
      throw ZipFormatException('Unsupported compression method ${e.method} for ${e.name}');
    }
    void emit(List<int> bytes) {
      if (bytes.isEmpty) return;
      crc.add(bytes);
      sink.add(bytes);
      written += bytes.length;
    }

    while (remaining > 0) {
      final n = remaining < chunk ? remaining : chunk;
      final buf = await _readAt(pos, n);
      pos += n;
      remaining -= n;
      if (inflater == null) {
        emit(buf);
      } else {
        inflater.process(buf, 0, buf.length);
        List<int>? out;
        while ((out = inflater.processed(flush: false)) != null) {
          emit(out!);
        }
      }
    }
    if (inflater != null) {
      List<int>? out;
      while ((out = inflater.processed(end: true)) != null) {
        emit(out!);
      }
    }
    if (written != e.size || crc.value != e.crc32) {
      throw ZipFormatException('Corrupted entry ${e.name} (CRC or size mismatch)');
    }
    return written;
  }

  // ---- central directory --------------------------------------------------

  static Future<List<ZipEntry>> _readCentralDirectory(
      RandomAccessFile raf, int length) async {
    // EOCD is within the last 22 + 65535 bytes.
    final tailLen = length < 65557 ? length : 65557;
    await raf.setPosition(length - tailLen);
    final tail = await raf.read(tailLen);
    var eocd = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (tail[i] == 0x50 && tail[i + 1] == 0x4b && tail[i + 2] == 0x05 && tail[i + 3] == 0x06) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) throw ZipFormatException('End of central directory not found');
    final bd = ByteData.sublistView(tail);
    var count = bd.getUint16(eocd + 10, Endian.little);
    var cdSize = bd.getUint32(eocd + 12, Endian.little);
    var cdOffset = bd.getUint32(eocd + 16, Endian.little);

    // ZIP64 locator sits right before the EOCD.
    if (count == 0xffff || cdSize == 0xffffffff || cdOffset == 0xffffffff) {
      final loc = eocd - 20;
      if (loc < 0 || bd.getUint32(loc, Endian.little) != 0x07064b50) {
        throw ZipFormatException('ZIP64 locator not found');
      }
      final eocd64Off = bd.getUint64(loc + 8, Endian.little);
      await raf.setPosition(eocd64Off);
      final z = ByteData.sublistView(Uint8List.fromList(await raf.read(56)));
      if (z.getUint32(0, Endian.little) != 0x06064b50) {
        throw ZipFormatException('ZIP64 end of central directory not found');
      }
      count = z.getUint64(32, Endian.little);
      cdSize = z.getUint64(40, Endian.little);
      cdOffset = z.getUint64(48, Endian.little);
    }
    if (cdOffset + cdSize > length) {
      throw ZipFormatException('Central directory lies past the end of the file');
    }

    await raf.setPosition(cdOffset);
    final cd = Uint8List.fromList(await raf.read(cdSize));
    final c = ByteData.sublistView(cd);
    final entries = <ZipEntry>[];
    var p = 0;
    for (var i = 0; i < count; i++) {
      if (p + 46 > cd.length || c.getUint32(p, Endian.little) != 0x02014b50) {
        throw ZipFormatException('Bad central directory entry #$i');
      }
      final flags = c.getUint16(p + 8, Endian.little);
      final method = c.getUint16(p + 10, Endian.little);
      final crc = c.getUint32(p + 16, Endian.little);
      var csize = c.getUint32(p + 20, Endian.little);
      var usize = c.getUint32(p + 24, Endian.little);
      final nameLen = c.getUint16(p + 28, Endian.little);
      final extraLen = c.getUint16(p + 30, Endian.little);
      final commentLen = c.getUint16(p + 32, Endian.little);
      var lho = c.getUint32(p + 42, Endian.little);
      final nameBytes = cd.sublist(p + 46, p + 46 + nameLen);
      final name = _decodeName(nameBytes, (flags & 0x800) != 0);
      // ZIP64 extra field.
      var x = p + 46 + nameLen;
      final xEnd = x + extraLen;
      while (x + 4 <= xEnd) {
        final id = c.getUint16(x, Endian.little);
        final sz = c.getUint16(x + 2, Endian.little);
        if (id == 0x0001) {
          var q = x + 4;
          if (usize == 0xffffffff) {
            usize = c.getUint64(q, Endian.little);
            q += 8;
          }
          if (csize == 0xffffffff) {
            csize = c.getUint64(q, Endian.little);
            q += 8;
          }
          if (lho == 0xffffffff) {
            lho = c.getUint64(q, Endian.little);
          }
        }
        x += 4 + sz;
      }
      entries.add(ZipEntry(
        name: name,
        method: method,
        compressedSize: csize,
        size: usize,
        crc32: crc,
        localHeaderOffset: lho,
        isDirectory: name.endsWith('/'),
      ));
      p = xEnd + commentLen;
    }
    return entries;
  }

  // ---- recovery scan for truncated archives -------------------------------

  static Future<List<ZipEntry>> _scanLocalHeaders(RandomAccessFile raf, int length) async {
    final entries = <ZipEntry>[];
    var pos = 0;
    while (pos + 30 <= length) {
      await raf.setPosition(pos);
      final h = Uint8List.fromList(await raf.read(30));
      if (h.length < 30) break;
      final bd = ByteData.sublistView(h);
      if (bd.getUint32(0, Endian.little) != 0x04034b50) break;
      final flags = bd.getUint16(6, Endian.little);
      final method = bd.getUint16(8, Endian.little);
      final crc = bd.getUint32(14, Endian.little);
      var csize = bd.getUint32(18, Endian.little);
      var usize = bd.getUint32(22, Endian.little);
      final nameLen = bd.getUint16(26, Endian.little);
      final extraLen = bd.getUint16(28, Endian.little);
      final rest = Uint8List.fromList(await raf.read(nameLen + extraLen));
      if (rest.length < nameLen + extraLen) break;
      final name = _decodeName(rest.sublist(0, nameLen), (flags & 0x800) != 0);
      final ex = ByteData.sublistView(rest);
      var x = nameLen;
      while (x + 4 <= rest.length) {
        final id = ex.getUint16(x, Endian.little);
        final sz = ex.getUint16(x + 2, Endian.little);
        if (id == 0x0001 && sz >= 16) {
          usize = ex.getUint64(x + 4, Endian.little);
          csize = ex.getUint64(x + 12, Endian.little);
        }
        x += 4 + sz;
      }
      // Sizes after the data (bit 3) can't be recovered without inflating;
      // Takeout doesn't write them that way, so stop there.
      if ((flags & 0x08) != 0 && csize == 0) break;
      final dataOff = pos + 30 + nameLen + extraLen;
      if (dataOff + csize > length) break; // truncated in the middle of an entry
      entries.add(ZipEntry(
        name: name,
        method: method,
        compressedSize: csize,
        size: usize,
        crc32: crc,
        localHeaderOffset: pos,
        isDirectory: name.endsWith('/'),
        dataOffset: dataOff,
      ));
      pos = dataOff + csize;
      if ((flags & 0x08) != 0) {
        // Skip an optional data descriptor.
        await raf.setPosition(pos);
        final d = Uint8List.fromList(await raf.read(4));
        if (d.length == 4 && ByteData.sublistView(d).getUint32(0, Endian.little) == 0x08074b50) {
          pos += 16;
        } else {
          pos += 12;
        }
      }
    }
    return entries;
  }

  static String _decodeName(List<int> bytes, bool utf8Flag) {
    // Takeout writes UTF-8 names; also accept UTF-8 without the flag, and fall
    // back to Latin-1 (close enough to CP437 for ASCII paths).
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return utf8Flag ? utf8.decode(bytes, allowMalformed: true) : latin1.decode(bytes);
    }
  }
}
