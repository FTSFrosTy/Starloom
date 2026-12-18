import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/sync.dart';

void main() {
  group('typed PC addresses', () {
    test('plain addresses use the usual port', () {
      expect(SyncService.parseAddress('100.101.102.103'), (host: '100.101.102.103', port: kSyncPort));
      expect(SyncService.parseAddress('  frosty  '), (host: 'frosty', port: kSyncPort));
      expect(SyncService.tidyAddress('192.168.1.23'), '192.168.1.23');
    });

    test('a port, a scheme and a trailing slash are understood', () {
      expect(SyncService.parseAddress('frosty:5000'), (host: 'frosty', port: 5000));
      expect(SyncService.tidyAddress('http://100.64.0.1:47811/'), '100.64.0.1');
      expect(SyncService.tidyAddress('100.64.0.1:5000'), '100.64.0.1:5000');
      expect(SyncService.addressUri('100.64.0.1:5000', '/hello').toString(), 'http://100.64.0.1:5000/hello');
      expect(SyncService.addressUri('100.64.0.1', '/hello').port, kSyncPort);
      expect(SyncService.hostOf('100.64.0.1:5000'), '100.64.0.1');
    });

    test('IPv6 in brackets', () {
      expect(SyncService.parseAddress('[fd7a:115c::1]:5000'), (host: 'fd7a:115c::1', port: 5000));
      expect(SyncService.tidyAddress('fd7a:115c::1'), '[fd7a:115c::1]');
    });

    test('nonsense is refused', () {
      expect(SyncService.parseAddress(''), isNull);
      expect(SyncService.parseAddress('my pc'), isNull);
      expect(SyncService.parseAddress('frosty:port'), isNull);
      expect(SyncService.parseAddress('frosty:99999'), isNull);
    });

    test('Tailscale addresses are spotted', () {
      expect(SyncService.isTailscale('100.64.0.1'), isTrue);
      expect(SyncService.isTailscale('100.127.255.254'), isTrue);
      expect(SyncService.isTailscale('100.128.0.1'), isFalse);
      expect(SyncService.isTailscale('192.168.1.2'), isFalse);
    });

    test('no Wi-Fi and nothing typed suggests a typed address', () {
      expect(PcSearch(noWifi: true).problem, PcSearch.noWifiMessage);
      expect(PcSearch(noWifi: true, typed: '100.64.0.1').problem, contains('100.64.0.1'));
    });
  });
}
