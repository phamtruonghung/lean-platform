import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../platform/account_bloc.dart';
import '../platform/routes.dart';
import 'capa.dart';

/// Whether the signed-in Account may write a CAPA's 5 Why chains (issue #210) —
/// the client's half of the server's own rule, which is an **or**: edit access
/// at the CAPA's Org Unit, *or* a place on its team.
///
/// The second half is why this reads the Account's own `employeeId`
/// (`app_users.employee_id`, which an Account need not have — an administrator
/// is not necessarily an Employee) and compares it against the team the CAPA
/// carries: the team lead is on the team, and so is every member. An
/// administrator reaches everywhere through the first half, exactly as
/// `canAct` answers for them on the server.
///
/// A top-level function rather than a local, for the reason
/// [holdsQualityAuthority] above is one: the Screen and each of the three
/// dialogs a writer may open ask it, and they are separate widgets — and it is
/// read **inside a build**, never hoisted into a route's builder, so the
/// control appears the moment `/me` answers rather than never.
bool mayEditCapaChains(BuildContext context, Capa capa) {
  final account = context.watch<AccountBloc>().state;
  if (account is! AccountApproved) return false;
  if (account.account.orgUnitScope.canWriteAt(capa.orgUnitId)) return true;
  final employeeId = account.account.employeeId;
  return employeeId != null && capa.team.any((member) => member.employeeId == employeeId);
}

/// Whether this Account **is the team lead's** on the CAPA (issue #211) — the
/// second half of the rule that decides who may record an effectiveness check.
///
/// It reads the Account's own Employee link (`app_users.employee_id`, which an
/// Account need not have: an administrator is not necessarily an Employee)
/// against the lead the CAPA carries. An Account with no Employee is never the
/// team lead; an Account whose Employee is a *member* of the team is not either,
/// and a member is exactly who may record the check.
///
/// A top-level function so the Screen and the address's own refusal ask the
/// same question once, and read **inside a build** for the reason the two
/// helpers above are: the answer arrives with `/me`.
bool isCapaTeamLeadAccount(BuildContext context, Capa capa) {
  final account = context.watch<AccountBloc>().state;
  if (account is! AccountApproved) return false;
  final employeeId = account.account.employeeId;
  if (employeeId == null) return false;
  return capa.teamLead?.employeeId == employeeId;
}

/// Whether this Account may record the CAPA's effectiveness check (issue #211)
/// — the client's half of the server's own two-part gate: **Quality authority
/// at the CAPA's Org Unit**, held by somebody who is **not the team lead**.
///
/// Both halves are read off the same `/me` scope every other per-record
/// permission is (ADR-0027): `canHoldQualityAt` is the authority ADR-0035 puts
/// on a Grant, and the Employee link is what says whose Account this is. An
/// administrator passes the first half everywhere, through the same reach the
/// server's `canAct` gives them.
bool mayRecordCapaEffectiveness(BuildContext context, Capa capa) {
  if (!holdsQualityAuthority(context, capa.orgUnitId)) return false;
  return !isCapaTeamLeadAccount(context, capa);
}
