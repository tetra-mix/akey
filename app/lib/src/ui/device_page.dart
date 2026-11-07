import 'package:flutter/material.dart';
import 'package:universal_ble/universal_ble.dart';

import '../app_controller.dart';
import '../core/events.dart';
import '../platform/system_integration.dart';
import '../protocol/akey_protocol.dart';
import '../transport/virtual_transport.dart';
import 'home_shell.dart';
import 'led_preview.dart';

class DevicePage extends StatelessWidget {
  const DevicePage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final dm = controller.devices;
    return ListenableBuilder(
      listenable: dm,
      builder: (context, _) {
        final info = dm.info;
        final connected = dm.link == LinkState.connected && info != null;
        return PageScaffold(
          title: 'デバイス',
          subtitle: 'キーホルダーを BLE で接続します。実機が無いときは仮想デバイスで試せます。',
          children: [
            if (dm.bluetooth != AvailabilityState.poweredOn)
              _Banner(icon: Icons.bluetooth_disabled, text: dm.bluetoothMessage),
            if (dm.lastError != null) _Banner(icon: Icons.error_outline, text: dm.lastError!),
            SectionCard(
              title: '接続状態',
              child: connected
                  ? _ConnectedInfo(controller: controller, info: info)
                  : _Disconnected(controller: controller),
            ),
            if (connected && dm.virtualDevice != null)
              _VirtualKeyCard(device: dm.virtualDevice!, controller: controller),
            if (connected && dm.deviceConfig != null)
              _DeviceConfigCard(controller: controller, initial: dm.deviceConfig!),
            if (!connected) _ScanCard(controller: controller),
            if (!connected)
              SectionCard(
                title: '仮想デバイス',
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('画面上の仮想キーで、実機と同じイベントを発生させます。API の開発やデモの準備に使えます。'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.tonalIcon(
                      onPressed: dm.connectVirtual,
                      icon: const Icon(Icons.developer_board),
                      label: const Text('仮想デバイスに接続'),
                    ),
                  ],
                ),
              ),
            const _LoginItemCard(),
          ],
        );
      },
    );
  }
}

/// ログイン時に AKey アプリを起動する（ブロックと API をいつでも使えるように）
class _LoginItemCard extends StatefulWidget {
  const _LoginItemCard();

  @override
  State<_LoginItemCard> createState() => _LoginItemCardState();
}

class _LoginItemCardState extends State<_LoginItemCard> {
  bool? _on;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    SystemIntegration.loginItem().then((v) {
      if (!mounted) return;
      setState(() {
        _on = v;
        _loaded = true;
      });
    });
  }

  Future<void> _set(bool on) async {
    try {
      final v = await SystemIntegration.setLoginItem(on);
      if (mounted) setState(() => _on = v);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ログイン項目を変更できませんでした: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    // この Mac では設定できない（macOS 12 など）ときは出さない
    if (_loaded && _on == null) return const SizedBox.shrink();
    return SectionCard(
      title: 'このアプリ',
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Mac にログインしたら AKey を起動する'),
        subtitle: const Text('ウインドウを閉じても AKey は動き続けます。完全に止めるときは ⌘Q で終了します。'),
        value: _on ?? false,
        onChanged: _loaded ? _set : null,
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: TextStyle(color: scheme.onErrorContainer))),
        ],
      ),
    );
  }
}

class _ConnectedInfo extends StatelessWidget {
  const _ConnectedInfo({required this.controller, required this.info});

  final AppController controller;
  final DeviceInfo info;

  @override
  Widget build(BuildContext context) {
    final dm = controller.devices;
    final isVirtual = dm.transport?.kind == 'virtual';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([controller.led, dm]),
          builder: (context, _) => LedPreview(
            state: controller.led.state,
            since: controller.led.since,
            mono: dm.info?.isMono ?? false,
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Icon(Icons.check_circle, color: Colors.green, size: 18),
                const SizedBox(width: 6),
                Text(info.name, style: Theme.of(context).textTheme.titleLarge),
              ]),
              const SizedBox(height: 6),
              Text(
                '${isVirtual ? '仮想デバイス' : 'BLE'} ・ ID ${info.id} ・ ファームウェア ${info.firmware} ・ ${info.board}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        Wrap(spacing: 8, children: [
          OutlinedButton(onPressed: dm.disconnect, child: const Text('切断')),
          if (!isVirtual) TextButton(onPressed: dm.forgetDevice, child: const Text('登録解除')),
        ]),
      ],
    );
  }
}

class _Disconnected extends StatelessWidget {
  const _Disconnected({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final dm = controller.devices;
    final s = controller.settings;
    final text = switch (dm.link) {
      LinkState.connecting => '接続しています…',
      LinkState.scanning when dm.isReconnecting => '「${s.lastDeviceName ?? s.lastDeviceId}」を探しています（見つかり次第自動で接続します）',
      LinkState.scanning => 'デバイスを検索しています…',
      _ => s.lastDeviceId != null ? '未接続（前回: ${s.lastDeviceName ?? s.lastDeviceId}）' : '未接続',
    };
    return Row(
      children: [
        if (dm.link == LinkState.connecting || dm.link == LinkState.scanning)
          const Padding(
            padding: EdgeInsets.only(right: 12),
            child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else
          const Padding(
            padding: EdgeInsets.only(right: 12),
            child: Icon(Icons.link_off, color: Colors.grey),
          ),
        Expanded(child: Text(text)),
        if (dm.isReconnecting) TextButton(onPressed: dm.disconnect, child: const Text('自動接続をやめる')),
      ],
    );
  }
}

class _ScanCard extends StatelessWidget {
  const _ScanCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final dm = controller.devices;
    final results = dm.scanResults;
    return SectionCard(
      title: 'デバイスを探す',
      trailing: dm.isScanning
          ? TextButton.icon(
              onPressed: dm.stopScan,
              icon: const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              label: const Text('停止'),
            )
          : FilledButton.icon(
              onPressed: dm.startScan,
              icon: const Icon(Icons.search),
              label: const Text('検索'),
            ),
      child: results.isEmpty
          ? Text(
              dm.isScanning ? 'AKey を探しています。デバイスの電源が入っているか確認してください。' : '「検索」を押すと近くの AKey を表示します。',
              style: Theme.of(context).textTheme.bodyMedium,
            )
          : Column(
              children: [
                for (final d in results)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.keyboard_alt_outlined),
                    title: Text(d.name?.isNotEmpty == true ? d.name! : '(名前なし)'),
                    subtitle: Text('${d.deviceId}${d.rssi != null ? ' ・ RSSI ${d.rssi}' : ''}'),
                    trailing: FilledButton.tonal(
                      onPressed: dm.link == LinkState.connecting
                          ? null
                          : () => dm.connectBle(d.deviceId, d.name ?? 'AKey'),
                      child: const Text('接続'),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _VirtualKeyCard extends StatelessWidget {
  const _VirtualKeyCard({required this.device, required this.controller});

  final VirtualTransport device;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      title: '仮想キー',
      child: Row(
        children: [
          Listener(
            onPointerDown: (_) => device.keyDown(),
            onPointerUp: (_) => device.keyUp(),
            onPointerCancel: (_) => device.keyUp(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 60),
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: device.isKeyDown ? scheme.primary : scheme.primaryContainer,
                borderRadius: BorderRadius.circular(18),
                boxShadow: device.isKeyDown
                    ? null
                    : [BoxShadow(color: scheme.shadow.withValues(alpha: 0.3), offset: const Offset(0, 4), blurRadius: 0)],
              ),
              transform: Matrix4.translationValues(0, device.isKeyDown ? 4 : 0, 0),
              alignment: Alignment.center,
              child: Text('KEY',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: device.isKeyDown ? scheme.onPrimary : scheme.onPrimaryContainer,
                  )),
            ),
          ),
          const SizedBox(width: 24),
          LedPreview(state: device.ledState, since: device.ledSince, size: 40),
          const SizedBox(width: 16),
          const Expanded(
            child: Text('クリック・ダブルクリック・長押しで実機と同じように判定されます。右の丸は仮想デバイスの LED です。'),
          ),
        ],
      ),
    );
  }
}

class _DeviceConfigCard extends StatefulWidget {
  const _DeviceConfigCard({required this.controller, required this.initial});

  final AppController controller;
  final DeviceConfig initial;

  @override
  State<_DeviceConfigCard> createState() => _DeviceConfigCardState();
}

class _DeviceConfigCardState extends State<_DeviceConfigCard> {
  late DeviceConfig _config = widget.initial;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final changed = _config.encode().toString() != widget.initial.encode().toString();
    return SectionCard(
      title: 'デバイス設定',
      trailing: FilledButton(
        onPressed: changed && !_saving ? _save : null,
        child: const Text('デバイスに保存'),
      ),
      child: Column(
        children: [
          _slider(
            'ダブルクリック判定',
            _config.doubleClickMs == 0 ? '無効（クリックが即時）' : '${_config.doubleClickMs} ms',
            _config.doubleClickMs.toDouble(), 0, 600, 12,
            (v) => setState(() => _config = _config.copyWith(doubleClickMs: v.round())),
          ),
          _slider(
            '長押し判定',
            '${_config.longPressMs} ms',
            _config.longPressMs.toDouble(), 300, 2000, 17,
            (v) => setState(() => _config = _config.copyWith(longPressMs: v.round())),
          ),
          _slider(
            'LED の明るさ',
            '${(_config.brightness / 255 * 100).round()} %',
            _config.brightness.toDouble(), 5, 255, null,
            (v) => setState(() => _config = _config.copyWith(brightness: v.round())),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('未接続時に青く点滅して知らせる'),
            value: _config.statusIndicator,
            onChanged: (v) => setState(() => _config = _config.copyWith(statusIndicator: v)),
          ),
        ],
      ),
    );
  }

  Widget _slider(String label, String value, double current, double min, double max, int? divisions,
      ValueChanged<double> onChanged) {
    return Row(
      children: [
        SizedBox(width: 140, child: Text(label)),
        Expanded(
          child: Slider(
            value: current.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(width: 150, child: Text(value, textAlign: TextAlign.end)),
      ],
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.controller.devices.writeDeviceConfig(_config);
      if (mounted) showSnack(context, 'デバイス設定を保存しました');
    } catch (e) {
      if (mounted) showSnack(context, '保存できませんでした: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}
