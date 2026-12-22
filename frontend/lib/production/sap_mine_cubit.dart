/// The person's claimed SAP output for one day (issue #715), shown on the output
/// view as its own line, "Từ SAP (đã nhận)", and never added to the scanned
/// totals. Best-effort: when SAP is unavailable the line is simply absent.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../platform/auth_gateway.dart';
import '../theme.dart';
import 'production_api.dart';
import 'sap_output.dart';

class SapMineCubit extends Cubit<SapMine?> {
  SapMineCubit({
    required ProductionApi productionApi,
    required AuthGateway authGateway,
  }) : _api = productionApi,
       _auth = authGateway,
       super(null);

  final ProductionApi _api;
  final AuthGateway _auth;

  Future<void> load(String date) async {
    final token = _auth.currentAccessToken;
    if (token == null) return;
    try {
      final mine = await _api.fetchSapMine(token, from: date, to: date);
      if (!isClosed) emit(mine);
    } on ProductionApiException {
      if (!isClosed) emit(null);
    }
  }
}

/// The line itself. Rebuilds its cubit when [date] changes.
class SapMineLine extends StatelessWidget {
  const SapMineLine({super.key, required this.date});

  final String date;

  static const ValueKey<String> lineKey = ValueKey<String>('sap-mine-line');

  @override
  Widget build(BuildContext context) {
    return BlocProvider<SapMineCubit>(
      key: ValueKey<String>('sap-mine|$date'),
      create: (context) => SapMineCubit(
        productionApi: context.read<ProductionApi>(),
        authGateway: context.read<AuthGateway>(),
      )..load(date),
      child: BlocBuilder<SapMineCubit, SapMine?>(
        builder: (context, mine) {
          if (mine == null) return const SizedBox.shrink();
          final l10n = AppLocalizations.of(context);
          return Padding(
            key: lineKey,
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Text(
              '${l10n.sapMineLine}: ${l10n.sapMineValue('${mine.totalQuantity}', '${mine.totalClaims}')}',
            ),
          );
        },
      ),
    );
  }
}
