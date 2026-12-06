# Personal data checklist — Law 91/2025/QH15 and Decree 356/2025/ND-CP

This file has two parts. Section 1 is the inventory of the personal data the
Platform holds: where it lives, why, who can read it, whether it is sensitive
and what the administrator's anonymise action does to it (ADR-0075). Section 2
maps the legal points of Law 91/2025/QH15 and Decree 356/2025/ND-CP to the code.
[ADR-0074](../adr/0074-injury-data-is-health-data-and-its-identity-is-code-gated.md) (injury data access) references
this file. Re-run the inventory on every major release: new tables, new
free-text columns and new permission codes all change it.

Migration references below are the timestamp prefix of the file in
`backend/migrations/`. "Baseline" is migration `1756000000000`. Permission
codes are those in `backend/src/modules/people/permissions.js`. Whether any
point is a legal obligation, and on what basis the data is processed, is for
the company to confirm with counsel; this file states what the code does.

## 1. Personal data the Platform holds

| # | Group | Where (tables.columns, creating migration) | Purpose | Who can see it | Sensitive? | On anonymise |
|---|-------|--------------------------------------------|---------|----------------|------------|--------------|
| 1 | Employee record | `employees`: employee_no, first_name, last_name, display_name (generated), hired_on, terminated_on, employment_type, default_org_unit_id, default_crew_id, cost_center_id, is_active, work_email (baseline); anonymised_at (1805900000000) | The directory of who works where | Every approved Account via `PPL_DIRECTORY_DISPLAY` (held by the standard role), no Org Unit scope per ADR-0009 (`people/directory-routes.js` 1-60). The response includes workEmail, hiredOn, terminatedOn, employmentType, Org Unit, crew, cost centre (`directory.js` 73-130). Written with `PPL_DIRECTORY_CHANGE` (admin) | No | employee_no and first_name become `ANON-<id>`, last_name empty, work_email NULL. Dates, employment type, Org Unit, crew, cost centre kept |
| 2 | Account and sign-in | `app_users`: email, display_name, employee_id, external_subject, last_login_at, is_active (baseline); `account_credentials`: password_hash, must_change_password (1801400000000); `account_sessions`: token_hash, created_at, expires_at, revoked_at (no IP or user agent); `app_user_org_units` (Grants: can_write, quality_authority, safety_authority); `app_user_roles` (1803400000000) | Sign in and authorisation | Administrators only: `GET /accounts` with `ADM_ACCOUNTS_DISPLAY` (`people/routes.js` 128). The directory shows the Employee, not the Account | No | email becomes `anon-<id>@anonymised.invalid`, display name `ANON-<id>`, external_subject cleared, deactivated. Sessions and credentials deleted. Roles and Grants kept |
| 3 | Floor PIN and device sign-in | `employee_floor_credentials`.pin_hash; `technician_identifications` (token_hash, expires_at per Employee); `floor_pin_attempts` (employee_no as typed, failure counts, lock time, 1802100000000); `assessment_sittings` (employee_id, token_hash); `floor_devices` (not personal) — all 1799400000000 unless stated | Sign in at a shared floor device, and sit an assessment there | Not shown on any Screen. Used by the floor sign-in code only | No | pin_hash row and technician_identifications deleted. `floor_pin_attempts` and `assessment_sittings` rows are kept (see 1.2) |
| 4 | Attendance and leave | `attendance_records`: employee_id, absence reason, note, recorded_by (1365 in baseline); `attendance_sheets`.confirmed_by_account_id; `leave_requests`: employee_id, starts_on, ends_on, note, decision_note, requested_by, decided_by, cancelled_by (1801300000000) | Daily attendance for the Site, and leave requests and decisions | Attendance sheets: anyone who can see the Site, via `PPL_ATTENDANCE_DISPLAY`. Worked hours of one Employee: any `PPL_ATTENDANCE_DISPLAY` holder, no Org Unit check (see 1.2). Leave requests: only the requester, the Employee's own Account, a write Grant reaching the Employee's Org Unit, and administrators (header of `people/leave-requests-routes.js`); `PPL_LEAVE_REQUESTS_DISPLAY` is held by everyone but reach decides | Leave note may carry health detail (CONTEXT.md): sensitive, to confirm with counsel | Notes blanked: `leave_requests.note`, `decision_note`, `attendance_records.note`. Dates, absence reason, who-recorded kept |
| 5 | Training, assessments and signatures | `training_records`.trainer_employee_id; `training_trainees`: employee_id, answer, answered_at, answered_by_*, evaluation, signature_id, signature_applied_as (1801700000000, 1801800000000, 1801900000000, 1802700000000); `assessment_attempts`: employee_id, score, final_score, marking_note, retake_reason; `assessment_attempt_questions`: chosen_option, other_text; `employee_signatures`: image (PNG bytea, at most 48 KiB), origin, set_by_account_id (1802600000000) | Record who was trained, assessed and signed for it | Training reads: `PPL_TRAINING_DISPLAY` (default group). Scores: the person, an administrator, or `PPL_ASSESSMENT_MARK` / `PPL_ASSESSMENT_CHANGE` with write reach (`people/assessment-routes.js` 462-470); `PPL_ASSESSMENT_DISPLAY` sees who was assigned. Signature: its owner reads and writes with `PPL_SIGNATURE_OWN`; an administrator with `PPL_DIRECTORY_CHANGE` for Employees without an Account. Any approved Account can fetch a signature applied to a training record, `GET /training/trainees/:traineeId/signature` with `PPL_TRAINING_DISPLAY` (`training-routes.js` 316-325, "a Signature is not a secret") | Signature image: to confirm with counsel (biometric-adjacent?). Scores: no | Signature images emptied in place. Answers, evaluation, `other_text`, `marking_note`, `retake_reason` kept (see 1.2) |
| 6 | Skills and assignments | `employee_skills`: employee_id, free-text note, assessed_by (1466 in baseline); `employee_assignments` (1308 in baseline) | Who can do which job, and where they are assigned | Site-visible through the people Module's skills and directory display codes (`people/skill-routes.js` uses Site visibility; code not individually verified) | No | `employee_skills.note` blanked. Assignments and skill levels kept |
| 7 | Safety incidents and injury data | `safety_incidents`: employee_id (injured), injury_type_id, body_part_id, description, reported_by, recorded_by_account_id, is_anonymous (baseline 2360); `safety_incident_events` (classification rows); `safety_observations`: observer_employee_id, recorded_by_account_id, description | Record and follow up safety events | Injury type, body part and who was hurt: `SAF_CLASSIFY` plus a Safety Grant, or the injured Employee's own Account (ADR-0074). `SAF_CLASSIFY` is on every role including the default group (1804000000000), so the Safety Grant is the real limit. Classification event rows are dropped for readers without the gate. reportedBy, recordedByAccountName and event changedBy names are not gated (`safety-incidents.js` 352-411, 664-682). Site visibility applies to the rest (`safety-incident-routes.js`) | Yes. Injury data is health data (ADR-0074). Legal basis to confirm with counsel | Kept, stays under the ADR-0074 gate. Free text can name the injured person (ADR-0074 residual risk) |
| 8 | Quality pictures | `quality_issue_images`: image bytea, caption, content_type, JPEG/PNG/WebP at most 5 MiB (1803300000000). Quality records carry detected_by, decided_by, recorded_by_account_id | Evidence of a defect | Anyone who can see the record's Site, via the record kind's `QLT_*_DISPLAY` code (`quality/issue-image-routes.js` 22-41) | Photos may incidentally show people; to confirm | Not touched |
| 9 | Work orders, maintenance, actions and CAPA owners | Maintenance: `work_orders`.assigned_to/completed_by/started_by; `work_order_labour`.employee_id; `work_order_tasks`.completed_by; `maintenance_requests`.reported_by/triaged_by; `meter_readings`.read_by. Actions: `capas`.team_lead_employee_id/effectiveness_verified_by; `capa_steps`.owner_employee_id; `capa_team_members`.employee_id; `action_items`.owner_employee_id/raised_by/closure_note; `action_phases`.owner_employee_id. KPI: `kpi_actuals`.entered_by/comment; `tier_meetings`.facilitator_employee_id | Name who did or owns the work | Actions: any Grant on an Org Unit of the Site, via `canSeeSite` and `ACT_LOG_DISPLAY` / `ACT_CAPA_DISPLAY` (`actions/action-routes.js` 24, 445, 494, 567: verified). Maintenance (`MTN_WORK_ORDERS_DISPLAY`), KPI (`INS_KPI_REVIEW_DISPLAY`): Site-visible via the Module's *_DISPLAY code (not individually verified) | No (free text may name people) | Ids kept (the Employee row is pseudonymised). Free text kept (see 1.2) |
| 10 | Shift handovers and output declarations | `shift_handovers`.*_by_account_id; `shift_handover_change_points`.employee_id; `shift_handover_actions`.owner_employee_id; `production_output_cartons` and `production_output_bags`.employee_id (1805300000000, whose labour output is credited to); `downtime_events`.reported_by/classified_by; `production_counts`.recorded_by; `measurements`.measured_by | Hand over a shift; credit output to the person who did the work | Site-visible via `PRD_HANDOVER_DISPLAY`, `PRD_OUTPUT_DISPLAY`, `PRD_CARTON_QC_DISPLAY` (not individually verified; routes are in `production/handover-routes.js`, `output-routes.js`, `carton-qc-routes.js`) | No | Ids kept. Free text kept |
| 11 | Audit trail | `audit_log`: old_values, new_values (JSON of whole rows), changed_by (Account id) | Who changed what | No API route reads it; only database operators (written by triggers) | Inherits from the rows it copies | Values masked for keys first_name, last_name, display_name, work_email, employee_no, email, external_subject, image, note, decision_note, pin_hash, only for tables `app_users`, `employees`, `employee_floor_credentials`, `employee_signatures`, `leave_requests`, `attendance_records`, `employee_skills`. changed_by elsewhere untouched. Not blanked: training answers, evaluation, `other_text`, `marking_note`, `retake_reason` |
| 12 | Privacy notice acknowledgements | `privacy_notice_acknowledgements`: app_user_id, notice_version, acknowledged_at (ON DELETE CASCADE to `app_users`); `privacy_notice_settings` is one company row (company_legal_name, company_address, dpo_name, dpo_email, dpo_phone, retention JSONB, notice_version), 1805800000000 | Show that an Account saw the notice version | Written with `ADM_ACCOUNTS_CHANGE` (no dedicated code). The notice itself is shown to every signed-in Account | No (the settings row is company data) | Kept, attached to the pseudonymised Account |

What the anonymise action does (`anonymise.js`, ADR-0075): it applies only to a
Departed (inactive) Employee, needs `ADM_ACCOUNTS_CHANGE`, runs in one
transaction and is idempotent.

### 1.1 Not stored

- Date of birth, national identity number, home address and salary are not held
  (baseline notes on `employees`).
- IP addresses are in no table. The sign-in throttle (`login-throttle.js`,
  `platform/client-address.js`) keeps client IP and email in process memory
  only. Sessions store no IP or user agent.
- The app log (`platform/log.js`) is JSON to stdout. Whether nginx
  (`dev/edge.nginx.conf` sets `X-Client-IP`) or any proxy in front of it logs
  IP addresses is outside the app: to confirm with the operator.

### 1.2 Gaps and observations

1. `GET /employees/:employeeId/work-hours` (`people/attendance-routes.js`
   264-277) has no Org Unit or Grant check. Any `PPL_ATTENDANCE_DISPLAY` holder
   (everyone) can read any Employee's confirmed worked hours. Review against
   ADR-0009 (open directory).
2. On safety incidents the reporter and recorder names (reportedBy,
   recordedByAccountName, event changedBy) are not behind the ADR-0074 gate.
3. Anonymise keeps `assessment_sittings` rows (token hashes; whether any is
   still a live credential was not checked), `floor_pin_attempts` (employee_no
   as typed), `privacy_notice_acknowledgements` and quality pictures.
4. Anonymise does not blank free text in training answers and evaluation,
   assessment `other_text`, `marking_note`, `retake_reason`, Actions
   (`closure_note`), KPI `comment` or the other free text listed under "Not
   covered" in ADR-0075.
5. `docs/user-guide/90-phu-luc-ma-quyen.md` lists 89 permission codes
   (generated up to migration 1804900000000). `permissions.js` has 93 (counted
   by unique quoted codes). Missing from the guide: `PRD_OUTPUT_DISPLAY`,
   `PRD_OUTPUT_CHANGE` (1805200000000), `PRD_CARTON_QC_DISPLAY`,
   `PRD_CARTON_QC_RECORD` (1805600000000); the per-role totals are stale too.
6. Privacy-notice writes use `ADM_ACCOUNTS_CHANGE`; there is no dedicated code.
7. `signatures.js` header says append-only, while anonymise overwrites the
   image in place.
8. Not individually verified: read scope for maintenance, KPI and production
   rows (groups 9 and 10), audit log read access (group 11), and the skills
   display code (group 6).

### 1.3 Text for the privacy notice Screen

**1. Employee record**
- EN: We hold your employee number, name, work email, hire and leave dates, employment type, Org Unit, crew and cost centre, so colleagues can find who works where. Every signed-in Account with `PPL_DIRECTORY_DISPLAY` can see it.
- VI: Chúng tôi lưu mã nhân viên, họ tên, email công việc, ngày vào và ngày nghỉ việc, loại hợp đồng, đơn vị, tổ và trung tâm chi phí để mọi người biết ai làm ở đâu. Mọi tài khoản đã đăng nhập có quyền `PPL_DIRECTORY_DISPLAY` đều xem được.

**2. Account and sign-in**
- EN: We hold your sign-in email, display name, a hashed password, sign-in sessions and your last sign-in time, to let you in and decide what you may do. Only administrators with `ADM_ACCOUNTS_DISPLAY` see it.
- VI: Chúng tôi lưu email đăng nhập, tên hiển thị, mật khẩu đã mã hóa, phiên đăng nhập và lần đăng nhập gần nhất để cho bạn vào hệ thống và phân quyền. Chỉ quản trị viên có quyền `ADM_ACCOUNTS_DISPLAY` xem được.

**3. Floor PIN and device sign-in**
- EN: We hold a hashed PIN, failed PIN attempts and short-lived sign-in tokens, so you can sign in at a shared floor device. No Screen shows them to other people.
- VI: Chúng tôi lưu mã PIN đã mã hóa, số lần nhập PIN sai và mã đăng nhập tạm thời để bạn đăng nhập trên thiết bị dùng chung tại xưởng. Không màn hình nào hiển thị các dữ liệu này cho người khác.

**4. Attendance and leave**
- EN: We hold your attendance, absence reasons, notes and leave requests with decisions, to run the daily sheet. Attendance is seen with `PPL_ATTENDANCE_DISPLAY`; leave only by you, your approvers and administrators.
- VI: Chúng tôi lưu chấm công, lý do vắng, ghi chú và đơn xin nghỉ cùng quyết định để quản lý bảng công hằng ngày. Chấm công xem được với quyền `PPL_ATTENDANCE_DISPLAY`; đơn nghỉ chỉ bạn, người duyệt và quản trị viên xem được.

**5. Training, assessments and signatures**
- EN: We hold your training records, assessment answers and scores, and your signature image, to show who was trained and signed. Training is seen with `PPL_TRAINING_DISPLAY`; your scores only by you, markers and administrators.
- VI: Chúng tôi lưu hồ sơ đào tạo, câu trả lời và điểm đánh giá, cùng hình chữ ký của bạn để chứng minh ai đã được đào tạo và ký. Đào tạo xem được với quyền `PPL_TRAINING_DISPLAY`; điểm chỉ bạn, người chấm và quản trị viên xem được.

**6. Skills and assignments**
- EN: We hold your skill levels, notes from skill assessments and your assignments, to plan who can do which job. People who can see your Site can see them.
- VI: Chúng tôi lưu mức kỹ năng, ghi chú đánh giá kỹ năng và phân công của bạn để lập kế hoạch ai làm được việc gì. Những người xem được nhà máy của bạn đều xem được.

**7. Safety incidents and injury data (sensitive)**
- EN: We hold safety incident and observation records, including who was hurt, injury type and body part, which is health data. Only people with `SAF_CLASSIFY` and a Safety Grant, or you, can see those three details.
- VI: Chúng tôi lưu hồ sơ sự cố và quan sát an toàn, gồm người bị thương, loại thương tích và bộ phận cơ thể; đây là dữ liệu sức khỏe. Chỉ người có `SAF_CLASSIFY` kèm quyền An toàn, hoặc chính bạn, xem được ba thông tin này.

**8. Quality pictures**
- EN: We hold pictures of defects, with captions, which may show people by chance. Anyone who can see the record's Site can see them, through the Quality `QLT_*_DISPLAY` code for that record.
- VI: Chúng tôi lưu ảnh lỗi chất lượng kèm chú thích, ảnh có thể vô tình có người. Ai xem được nhà máy của hồ sơ đó đều xem được ảnh, thông qua quyền `QLT_*_DISPLAY` của loại hồ sơ.

**9. Work orders, maintenance, actions and CAPA owners**
- EN: We record your name as assignee, owner, team member or reporter on work orders, requests, actions and CAPAs, to show who does the work. People who can see the Site see it, with `MTN_WORK_ORDERS_DISPLAY`, `ACT_LOG_DISPLAY` or `ACT_CAPA_DISPLAY`.
- VI: Chúng tôi ghi tên bạn là người được giao, người phụ trách, thành viên nhóm hoặc người báo cáo trên lệnh công việc, yêu cầu, hành động và CAPA để biết ai làm việc gì. Người xem được nhà máy sẽ thấy, với quyền `MTN_WORK_ORDERS_DISPLAY`, `ACT_LOG_DISPLAY` hoặc `ACT_CAPA_DISPLAY`.

**10. Shift handovers and output declarations**
- EN: We record your name on shift handovers and on the cartons and bags whose output is credited to you, to hand over shifts and credit work. It is seen with `PRD_HANDOVER_DISPLAY` or `PRD_OUTPUT_DISPLAY`.
- VI: Chúng tôi ghi tên bạn trên biên bản giao ca và trên các thùng, bao mà sản lượng được tính cho bạn, để giao ca và ghi nhận công việc. Xem được với quyền `PRD_HANDOVER_DISPLAY` hoặc `PRD_OUTPUT_DISPLAY`.

**11. Audit trail**
- EN: We keep a log of changes, with the account that made each change and the old and new values, to show who changed what. When an Employee is anonymised, personal fields in the log are masked.
- VI: Chúng tôi lưu nhật ký thay đổi, gồm tài khoản thực hiện cùng giá trị cũ và mới, để biết ai đã sửa gì. Khi một nhân viên được ẩn danh, các trường cá nhân trong nhật ký sẽ bị che.

**12. Privacy notice acknowledgements**
- EN: We record which version of this notice your Account acknowledged and when, to show you were informed. Administrators with `ADM_ACCOUNTS_CHANGE` manage the notice.
- VI: Chúng tôi ghi lại phiên bản thông báo này mà tài khoản của bạn đã xác nhận và thời điểm xác nhận, để chứng minh bạn đã được thông báo. Quản trị viên có quyền `ADM_ACCOUNTS_CHANGE` quản lý thông báo.

## 2. Legal checklist

"Law" is Law 91/2025/QH15 and "Decree" is Decree 356/2025/ND-CP. This file
cites no article numbers: where a point needs one, it is marked "article to
confirm with counsel". Nothing here is legal advice; a "what the Platform does"
cell states the code's behaviour only. Test names are in `frontend/test/` (Flutter)
and `backend/test/integration/`.

| Point | What the Platform does | Where | Still to do by the operator / counsel |
|-------|------------------------|-------|----------------------------------------|
| Notice to the data subject (Law and Decree; article to confirm with counsel) | A public Screen `/privacy-notice` lists the data groups from section 1, who sees them, the company, the DPO contact, retention rows, and how to ask for correction or erasure. Linked from sign-in and the account menu | `frontend/lib/people/privacy_notice_screen.dart`; `backend/src/modules/people/privacy-notice.js`, `auth-routes.js` `GET /privacy-notice`; migration 1805800000000; tests `frontend/test/privacy_notice_test.dart`, `backend/test/integration/privacy-notice.test.js`; user guide ch. 11.1 | Have counsel confirm the notice content satisfies the Law and Decree (required contents, language, how it is delivered to staff who do not use the Platform) |
| Consent and acknowledgement | An Account that has not acknowledged the current notice version is held on `/privacy-notice/acknowledge` after the temporary-password change until it ticks the box and continues. The Platform stores the version and time. Raising the version makes everyone re-acknowledge | `frontend/lib/people/privacy_acknowledgement_screen.dart`; `privacy_notice_acknowledgements` table; tests `privacy_acknowledgement_test.dart`, `privacy-notice.test.js`; user guide ch. 11.2 | An acknowledgement that the notice was read is not necessarily legal consent. The legal basis for processing employee data (employment contract, legal obligation, consent or other) is to confirm with counsel, and whether separate consent is needed for any group |
| Sensitive data (injury, and possibly leave notes) | Injury type, body part and who was hurt are treated as health data and shown only to `SAF_CLASSIFY` holders with a Safety Grant, or the injured Employee's own Account. Leave and attendance notes may carry health detail and are flagged in 1 (row 4) | ADR-0074; `backend/src/modules/safety/safety-incidents.js`; test `backend/test/integration/safety-injury-access.test.js` | Legal basis and any extra conditions for health data: to confirm in ADR-0074 with counsel. Decide whether leave and attendance notes need the same gate. Gaps 1.2 items 2 and 8 |
| Access control | Every route checks a permission code; Org Unit Grants scope reads and writes; the default role group carries the display codes. The Employee directory is deliberately open to every approved Account | `backend/src/modules/people/permissions.js`; ADR-0009; user guide `90-phu-luc-ma-quyen.md` | Counsel to confirm the open directory (ADR-0009) is proportionate for the fields it shows. Review gap 1.2 item 1 (work hours). Update the user guide's permission table (gap 1.2 item 5) |
| Data minimisation | Date of birth, national identity number, home address, salary and IP addresses are not stored; sessions keep no IP or user agent. Anonymise removes identifying fields | Section 1.1; baseline migration `1756000000000`; `anonymise.js` | Check the proxy in front of the app does not log IPs beyond what is needed; counsel to confirm the stored groups are necessary for each purpose |
| Correction | An administrator edits Employee records (`PPL_DIRECTORY_CHANGE`). The notice tells the person to ask the DPO contact | `people/directory-routes.js`; notice Screen "Chỉnh sửa và xóa dữ liệu" | Operator sets a request procedure and time limit with counsel (article to confirm with counsel); route the DPO mailbox to an administrator |
| Erasure and anonymisation | An administrator anonymises a Departed Employee from the Employee page (`ADM_ACCOUNTS_CHANGE`, confirm dialog, irreversible, one transaction, idempotent). Name, employee number, work email, Account email, credentials, sessions, signature images and listed notes are removed; dates, work history and ids are kept for ISO and audit purposes. The audit log's personal fields are masked | ADR-0075; `backend/src/modules/people/anonymise.js`; tests `backend/test/integration/anonymise.test.js`, `frontend/test/employee_anonymise_test.dart`; user guide ch. 11.4 | Counsel to confirm that keeping pseudonymised history is acceptable and what must be erased on request. Close gaps 1.2 items 3, 4 and 7 (data kept after anonymise). There is no erasure for an Employee who has not departed |
| Retention | The notice shows retention rows an administrator types in (category and period). Nothing is enforced by the Platform | `privacy_notice_settings.retention`; Screen `/privacy-notice-settings`; ADR-0075; tests `frontend/test/privacy_notice_settings_test.dart`, `privacy-notice.test.js`; user guide ch. 11.3 | There is no scheduled purge or automatic anonymisation (no job in `backend/src` does this; `assessment-sweep.js` only finalises assessment attempts). The operator must set the periods with counsel and run the anonymise action by hand, or request a job |
| Security of processing | Passwords and PINs are stored as scrypt hashes (`platform/secrets`); sessions store a token hash, expire and can be revoked; sign-in is throttled and checked in constant time; the API connects as a database role that owns nothing (ADR-0072 "the API runs as a role that owns nothing"); every base table has row-level security enabled as deny-all | `people/sign-in.js`, `login-throttle.js`; ADR-0072 (`0072-the-api-runs-as-a-role-that-owns-nothing.md`); migrations 1799400000000 and later; test `backend/test/integration/rls.test.js`, `account-password.test.js`, `must-change-password.test.js` | Operator: TLS at the edge, backups and their encryption and retention, database and host access, patching. A security review against the Decree's technical measures: to confirm with counsel |
| Audit and logging | Database triggers write `audit_log` (who, old and new row values). No API route reads it, so only database operators can. App logs are JSON on stdout | Section 1 row 11; ADR-0075; `platform/log.js` | Decide who may read the audit log and how access is controlled and logged; retention of the audit log and of proxy logs |
| Data-protection contact and DPO | The company's DPO name, email and phone are entered by an administrator and shown on the notice | `/privacy-notice-settings`; user guide ch. 11.3 | Designate the person or unit; whether a formal DPO or department is required and its registration: to confirm with counsel |
| Impact-assessment dossier | Not produced by the Platform. Section 1 can feed it | This file, section 1 | Operator prepares the processing impact-assessment dossier (Decree 356/2025/ND-CP; article, deadline and filing authority to confirm with counsel) |
| Cross-border transfer | The Platform has no feature that sends data abroad. Where it is hosted is a deployment choice | `deploy/`, `dev/edge.nginx.conf` | Operator states the hosting location and any foreign processor or backup site; whether a transfer assessment is required: to confirm with counsel |
| Breach notification | The Platform has no breach-detection or notification feature | None | Operator writes a breach procedure (who decides, who notifies the authority and staff, and within what time limit: to confirm with counsel) |
| Third-party licences | Bundled third-party code and fonts have their licences shipped | `THIRD_PARTY_NOTICES.md`; `frontend/web/vendor/zxing-wasm/LICENSE` and `LICENSE.zxing-cpp`; `frontend/assets/fonts/LICENSE` | Re-check on every new dependency |
| Accessibility | Images carry semantic labels so screen readers can describe them (quality pictures, signatures) | `frontend/lib/quality/issue_images_section.dart`, `frontend/lib/people/*signature*`; test `frontend/test/image_semantics_test.dart` | Whether an accessibility duty applies to the notice: to confirm with counsel |

## 3. Operator and counsel to-do

- [ ] Enter the company's legal name and address in **Thông báo dữ liệu cá nhân** (`/privacy-notice-settings`).
- [ ] Designate the DPO or unit and enter name, email and phone there.
- [ ] Agree retention periods per data group with counsel and enter them; decide who runs the anonymise action and when (there is no automatic purge).
- [ ] Counsel: confirm the legal basis for each data group, including whether acknowledgement is enough or consent is required.
- [ ] Counsel: confirm health-data handling for injury data in ADR-0074 and decide on leave and attendance notes.
- [ ] Counsel: confirm the open directory (ADR-0009) is proportionate.
- [ ] Counsel: review the notice text (section 1.3 and the Screen) against the Law and Decree.
- [ ] Prepare the impact-assessment dossier and confirm its deadline and filing.
- [ ] State the hosting location, any foreign processors or backups, and whether a cross-border assessment applies.
- [ ] Write the breach-notification procedure.
- [ ] Confirm what the proxy in front of the app logs (IP addresses) and its retention (1.1).
- [ ] Decide who may read the audit log and how.
- [ ] Settle the gaps in 1.2: 1 work hours with no Org Unit check; 2 reporter names outside the injury gate; 3 and 4 data kept after anonymise; 5 stale permission table in the user guide; 6 no dedicated permission code for the notice; 7 `signatures.js` header says append-only; 8 unverified read scopes.
- [ ] Take screenshots for user guide chapter 11 (it has none yet).

## 4. Re-running this checklist

Re-run on every major release.

1. List migrations added since the last run (`git log --oneline -- backend/migrations`); for each new table or column holding personal data, add or update a row in section 1 and a paragraph in 1.3.
2. Re-derive permission codes from `backend/src/modules/people/permissions.js` and compare with `docs/user-guide/90-phu-luc-ma-quyen.md`; re-check who holds each code that gates personal data.
3. Re-check what `anonymise.js` clears against the new columns (and the "Not covered" list in ADR-0075).
4. Re-run the named tests: `backend/test/integration/privacy-notice.test.js`, `anonymise.test.js`, `safety-injury-access.test.js`, `rls.test.js`; and in `frontend/test/` `privacy_notice_test.dart`, `privacy_acknowledgement_test.dart`, `privacy_notice_settings_test.dart`, `employee_anonymise_test.dart`, `image_semantics_test.dart`.
5. Check `THIRD_PARTY_NOTICES.md` against new dependencies.
6. Bump the notice version if the notice text changed materially, so everyone re-acknowledges.
7. Re-read section 3 and tick or add items; record the date and commit of the run below.

Last run: (not yet recorded)
