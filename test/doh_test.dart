// DoH JSON parsing unit test: pure helpers, no network.
// Canned dns-json responses (shape verified live 2026-12-01:
// cloudflare-dns.com answers CNAME chains then A records,
// dns.google /resolve answers A records directly).
import 'package:flutter_test/flutter_test.dart';
import 'package:movie/api.dart';

void main() {
  test('dohARecords extracts A records after a CNAME chain', () {
    const json = {
      'Status': 0,
      'Answer': [
        {
          'name': 'cj.lziapi.com.',
          'type': 5,
          'TTL': 38,
          'data': 'ba13f3df.alzcname.com.',
        },
        {
          'name': 'ba13f3df.alzcname.com.',
          'type': 5,
          'TTL': 38,
          'data': 'lz7.alzcname.com.',
        },
        {
          'name': 'lz7.alzcname.com',
          'type': 1,
          'TTL': 38,
          'data': '74.113.236.162',
        },
        {
          'name': 'lz7.alzcname.com',
          'type': 1,
          'TTL': 38,
          'data': '37.77.86.114',
        },
      ],
    };
    expect(
      dohARecords(json),
      ['74.113.236.162', '37.77.86.114'],
    );
    expect(dohCnameTarget(json), 'ba13f3df.alzcname.com');
  });

  test('dohARecords extracts direct A records', () {
    const json = {
      'Status': 0,
      'Answer': [
        {'name': 'bfzyapi.com.', 'type': 1, 'TTL': 300, 'data': '172.67.70.134'},
        {'name': 'bfzyapi.com.', 'type': 1, 'TTL': 300, 'data': '104.26.7.139'},
      ],
    };
    expect(dohARecords(json), ['172.67.70.134', '104.26.7.139']);
    expect(dohCnameTarget(json), isNull);
  });

  test('doh helpers tolerate missing or empty Answer', () {
    expect(dohARecords({'Status': 3}), isEmpty);
    expect(dohCnameTarget({'Status': 3}), isNull);
    expect(dohARecords({}), isEmpty);
    expect(dohCnameTarget({}), isNull);
    expect(
      dohARecords({
        'Status': 0,
        'Answer': [
          {'name': 'x.', 'type': 5, 'TTL': 60, 'data': 'y.example.'},
        ],
      }),
      isEmpty,
    );
    expect(
      dohCnameTarget({
        'Status': 0,
        'Answer': [
          {'name': 'x.', 'type': 5, 'TTL': 60, 'data': 'y.example.'},
        ],
      }),
      'y.example',
    );
  });
}
