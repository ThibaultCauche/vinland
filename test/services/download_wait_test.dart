import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/download_worker_service.dart';

/// Rejoue une suite de reponses du worker ; null = pas de reponse.
class _ScriptedWorker extends DownloadWorkerService {
  _ScriptedWorker(this.responses);

  final List<DownloadJobStatus?> responses;
  var calls = 0;

  @override
  Future<DownloadJobStatus?> getJobStatus(String jobId) async {
    final i = calls < responses.length ? calls : responses.length - 1;
    calls++;
    return responses[i];
  }
}

const _running = DownloadJobStatus(state: DownloadJobState.running);
const _done = DownloadJobStatus(state: DownloadJobState.done);

void main() {
  test(
      'une coupure reseau pendant un telechargement ne le marque plus en '
      'echec', () async {
    final worker = _ScriptedWorker([_running, null, null, null, _done]);
    final result =
        await worker.waitForCompletion('job', pollInterval: Duration.zero);
    expect(result.state, DownloadJobState.done);
  });

  test('un NAS vraiment injoignable finit quand meme en echec', () async {
    final worker = _ScriptedWorker([null]);
    final result = await worker.waitForCompletion('job',
        pollInterval: Duration.zero, maxMissedPolls: 4);
    expect(result.state, DownloadJobState.failed);
    expect(worker.calls, 4);
  });

  test('le compteur de coupures repart de zero a chaque reponse', () async {
    final worker =
        _ScriptedWorker([null, null, _running, null, null, _running, _done]);
    final result = await worker.waitForCompletion('job',
        pollInterval: Duration.zero, maxMissedPolls: 3);
    expect(result.state, DownloadJobState.done);
  });
}
