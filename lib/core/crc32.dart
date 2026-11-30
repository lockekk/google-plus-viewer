import 'dart:typed_data';

/// Incremental CRC-32 (IEEE 802.3), used to verify every entry read from a zip.
class Crc32 {
  static final Uint32List _table = () {
    final t = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
      }
      t[n] = c;
    }
    return t;
  }();

  int _crc = 0xffffffff;

  void add(List<int> data) {
    var c = _crc;
    for (final b in data) {
      c = _table[(c ^ b) & 0xff] ^ (c >> 8);
    }
    _crc = c;
  }

  int get value => _crc ^ 0xffffffff;

  static int of(List<int> data) => (Crc32()..add(data)).value;
}
