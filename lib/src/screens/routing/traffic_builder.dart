import 'package:flutter/material.dart';

import '../../models/route_traffic.dart';
import '../../services/build_capabilities.dart';
import '../../services/website_rules.dart';

/// Listen near the surface that draws counts. A tick must never invalidate
/// the proxy provider, the catalogue layout or a form in another route.
class TrafficBuilder extends StatefulWidget {
  const TrafficBuilder({super.key, required this.store, required this.builder});

  final WebsiteRules store;
  final Widget Function(BuildContext, RouteTraffic) builder;

  @override
  State<TrafficBuilder> createState() => _TrafficBuilderState();
}

class _TrafficBuilderState extends State<TrafficBuilder>
    with WidgetsBindingObserver {
  bool _visible = false;
  bool _watching = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        !BuildCapabilities.usesPacketTunnel &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _sync(state);
    if (_watching) _changed();
  }

  void _changed() => setState(() {});

  void _attach(WebsiteRules store) {
    store.traffic.addListener(_changed);
    store.watchTraffic();
  }

  void _detach(WebsiteRules store) {
    store.traffic.removeListener(_changed);
    store.unwatchTraffic();
  }

  void _sync(AppLifecycleState? state) {
    final watch =
        _visible && (state == null || state == AppLifecycleState.resumed);
    if (watch == _watching) return;
    _watching = watch;
    if (watch) {
      _attach(widget.store);
    } else {
      _detach(widget.store);
    }
  }

  @override
  void didUpdateWidget(TrafficBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_watching && widget.store != oldWidget.store) {
      _detach(oldWidget.store);
      _attach(widget.store);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_watching) _detach(widget.store);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.store.traffic.value);
}
