import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/core/images/download_scheduler.dart';

void main() {
  test('concede huecos hasta el máximo y el resto espera', () async {
    final scheduler = DownloadScheduler(maxActive: 2, maxPrefetchActive: 1);
    final a = await scheduler.acquire('a', prefetch: false);
    final b = await scheduler.acquire('b', prefetch: false);
    var cGranted = false;
    final c = scheduler.acquire('c', prefetch: false)
      ..then((_) => cGranted = true);
    await Future<void>.delayed(Duration.zero);
    expect(scheduler.active, 2);
    expect(scheduler.waiting, 1);
    expect(cGranted, isFalse);
    scheduler.release(a);
    final slot = await c;
    expect(scheduler.active, 2);
    scheduler.release(b);
    scheduler.release(slot);
    expect(scheduler.active, 0);
  });

  test('lo que se ve pasa antes que las precargas, y la última pedida primero', () async {
    final scheduler = DownloadScheduler(maxActive: 1, maxPrefetchActive: 1);
    final hold = await scheduler.acquire('ocupa', prefetch: false);
    final order = <String>[];
    // Cada descarga libera su hueco en cuanto se concede.
    Future<void> run(String key, {required bool prefetch}) => scheduler
        .acquire(key, prefetch: prefetch)
        .then((slot) {
          order.add(key);
          scheduler.release(slot);
        });
    final all = Future.wait([
      run('precarga', prefetch: true),
      run('vista-1', prefetch: false),
      run('vista-2', prefetch: false),
    ]);
    scheduler.release(hold);
    await all;
    // La última a la vista, luego la anterior, y la precarga al final.
    expect(order, ['vista-2', 'vista-1', 'precarga']);
  });

  test('las precargas salen en el orden pedido y nunca pasan del tope', () async {
    final scheduler = DownloadScheduler(maxActive: 4, maxPrefetchActive: 2);
    final granted = <String>[];
    for (final key in ['p1', 'p2', 'p3', 'p4']) {
      scheduler.acquire(key, prefetch: true).then((s) => granted.add(s.key));
    }
    await Future<void>.delayed(Duration.zero);
    // Solo dos de las cuatro, y las más cercanas (las primeras pedidas).
    expect(granted, ['p1', 'p2']);
    expect(scheduler.active, 2);
    expect(scheduler.waiting, 2);
    // Aunque queden huecos libres, una precarga no los usa; la vista sí.
    final seen = await scheduler.acquire('vista', prefetch: false);
    expect(scheduler.active, 3);
    scheduler.release(seen);
  });

  test('promover una precarga en cola la pone por delante de las demás', () async {
    final scheduler = DownloadScheduler(maxActive: 1, maxPrefetchActive: 1);
    final busy = await scheduler.acquire('ocupa', prefetch: false);
    final order = <String>[];
    scheduler.acquire('lejana', prefetch: true).then((s) => order.add(s.key));
    scheduler.acquire('cercana', prefetch: true).then((s) => order.add(s.key));
    scheduler.promote('cercana');
    scheduler.release(busy);
    await Future<void>.delayed(Duration.zero);
    expect(order, ['cercana']);
  });

  test('descartar precargas en cola: solo las que no están en la ventana', () async {
    final scheduler = DownloadScheduler(maxActive: 1, maxPrefetchActive: 1);
    final busy = await scheduler.acquire('ocupa', prefetch: false);
    final results = <String, Object?>{};
    for (final key in ['dentro', 'fuera']) {
      scheduler
          .acquire(key, prefetch: true)
            .then<void>(
              (s) => results[key] = 'ok',
              onError: (Object e) => results[key] = e,
            );
    }
    final foreground = scheduler.acquire('vista', prefetch: false);
    expect(scheduler.dropPrefetch({'dentro'}), 1);
    await Future<void>.delayed(Duration.zero);
    expect(results['fuera'], isA<DownloadSuperseded>());
    expect(results.containsKey('dentro'), isFalse, reason: 'sigue esperando');
    // La vista nunca se descarta.
    scheduler.release(busy);
    expect((await foreground).key, 'vista');
  });

  test('devolver dos veces el mismo hueco no rompe la cuenta', () async {
    final scheduler = DownloadScheduler(maxActive: 2, maxPrefetchActive: 1);
    final slot = await scheduler.acquire('a', prefetch: false);
    scheduler
      ..release(slot)
      ..release(slot);
    expect(scheduler.active, 0);
    final again = await scheduler.acquire('b', prefetch: false);
    expect(scheduler.active, 1);
    scheduler.release(again);
  });
}
