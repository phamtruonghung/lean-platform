/// The People Module's client entry point (ADR-0012's client mirror of
/// ADR-0006), the counterpart of `backend/src/modules/people/index.js`.
///
/// A client Module exposes its Blocs and models here, never its widgets — so
/// Maintenance's Asset form drives `OrgUnitPickerBloc` and renders its own
/// single-select view of the tree, rather than importing `OrgUnitPicker`,
/// which is a Grant editor and belongs to People's Approval flow.
///
/// `lib/platform/` is not a cross-Module consumer and does not go through
/// here: it is the mounting layer, the same special case `src/index.js` is
/// for `router` on the server. `people_api.dart` lives inside this Module and
/// is reached from outside through the export below.
library;

export 'people_api.dart'
    show AccountActive, AccountPendingApproval, PeopleApi, PeopleApiException;
export 'assignee_candidate.dart' show AssigneeCandidate, HeldSkill;
export 'employee.dart' show Employee;
export 'employee_link_picker.dart' show EmployeeLinkPicker;
export 'employee_ref.dart' show EmployeeRef;
export 'org_unit.dart' show OrgUnitNode, Site;
export 'org_unit_picker_bloc.dart'
    show
        OrgUnitPickerBloc,
        OrgUnitPickerState,
        OrgUnitPickerStarted,
        OrgUnitPickerSiteSelected,
        OrgUnitPickerExpanded,
        OrgUnitPickerCollapsed,
        OrgUnitRow,
        SitesStatus;
export 'floor_training_bloc.dart'
    show
        FloorTrainingBloc,
        FloorTrainingEvent,
        FloorTrainingIdentified,
        FloorTrainingAnswered,
        FloorTrainingState;
export 'floor_training_dialog.dart' show FloorTrainingDialog;
export 'floor_assessment_bloc.dart'
    show
        FloorAssessmentBloc,
        FloorAssessmentEvent,
        FloorAssessmentIdentified,
        FloorAssessmentStarted,
        FloorAssessmentOptionChosen,
        FloorAssessmentOtherChanged,
        FloorAssessmentMoved,
        FloorAssessmentExpired,
        FloorAssessmentSubmitted,
        FloorAssessmentResultRequested,
        FloorAssessmentState,
        FloorAssessmentIdentifying,
        FloorAssessmentListed,
        FloorAssessmentSitting;
export 'floor_assessment_dialog.dart' show FloorAssessmentDialog;
export 'skill.dart' show Skill;
