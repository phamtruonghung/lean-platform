# Platform

One application for running a manufacturing plant: it records the work that
happens on the floor and reports the numbers that work produces.

## Language

### The product

**Platform**:
This product. One application, one database, covering the plant. Named for lean
manufacturing, not for any hosting arrangement — the k3s repo that once carried
the name is unrelated to it.
_Avoid_: The k3s platform, webapp-k8s-promox, infrastructure, system

**Module**:
A functional area of the Platform that records real work — Maintenance,
Employees, Quality — and produces the measurements KPIs are calculated from. A Module is
a slice of one application, never a separately deployed app.
_Avoid_: App, service, pillar, subsystem

### The plant

**Site**:
One plant. Sites are plural and independent: each keeps its own shift pattern
and its own local time, so a production day means something different at each.
Every part of the plant hierarchy belongs to exactly one Site.
_Avoid_: Factory, location, facility, plant (use Site in prose about the model)

**Production day**:
The span the plant counts a day's work against, beginning when a Site's
first shift begins rather than at midnight. It differs between Sites for the
same reason the Site entry above already does: each keeps its own shift
pattern and its own local time. Every event this Platform records is filed
against the production day its own shift fell within, never the calendar
date a clock happened to show at the time.
_Avoid_: Calendar day, date, 24-hour period

**Org Unit**:
A node in a Site's hierarchy — area, department, section, line, cell or work
centre. Org Units form a tree, so "everything under Line 3" is a single question.
What a KPI is measured against, what a person is granted access to, and where an
Asset sits are all Org Units.
_Avoid_: Department (that is one kind of Org Unit), team, group, node

**Section**:
The Org Unit that hands a shift over: a level between a department and an area,
so Cutting, Shaping, Raschel and Warping sit beneath one as areas. SC
(Self-Closing) and TX are sections. A Section is where a Shift handover is
recorded, which is why the word names a level of the tree and not any group of
people who happen to work together.
_Avoid_: Team, group, sub-department, shop floor (the plant's word in speech,
not the model's)

**Entry point**:
The topmost Org Unit an Account is granted in a Site — where its own scope
begins when browsing the tree down from the top, since a grant reaches
downward only and a deep grant's own ancestors are not themselves granted. An
Account may hold several entry points in one Site; one granted a Site's root
has exactly one, the root itself.
_Avoid_: Root Org Unit (a property of the tree, not of a particular Account's
grants)

**Import**:
Submitting a whole branch (or several) of a Site's Org Unit hierarchy in one
call, rows keyed by their own `code` rather than a database id since most of
them do not exist yet — the file a spreadsheeter prepares offline, not a row
typed one at a time through the ordinary create. Validated whole before
anything is applied, and applied in one transaction: a single invalid or
out-of-scope row means none of the import happened, never a partial
hierarchy left behind.
_Avoid_: Upload (nothing here is a stored file — the request is JSON, kept
only long enough to validate and apply), bulk create, migration (a schema
change, an unrelated word this codebase already uses for that)

### The people

**Employee**:
A person the plant employs, recorded once and referenced everywhere — the
technician a job is assigned to, the operator a shift is booked for, the holder
of a qualification. An Employee need not be able to sign in; most of a plant
cannot.
_Avoid_: Staff member, worker, person, resource, user

**Departed**:
An Employee who no longer works at the plant. Departed is a flag
(`is_active = false`, with the date recorded), never a deletion: the record
stays, since an Employee's history is what answers "who worked here last
March" — a question this Platform must still be able to answer after they
leave.
_Avoid_: Terminated, ex-employee, removed, deleted

**Signature**:
An Employee's own mark, kept once and applied wherever they would otherwise
sign a sheet by hand. A record keeps which Signature was applied to it, when,
and whether it was the one the person had stored or one drawn on the spot — so
a Signature replaced later never changes a sheet already signed. Most of a
plant holds one without ever signing in, so an administrator may set it for an
Employee who has no Account, and the Employee's own supersedes it the moment
they can set one.
_Avoid_: E-signature, digital signature (each names a legal standard this
Platform does not claim), wet signature, sign-off (that is an Approval, a
different act), autograph

**Directory**:
The searchable listing of Employees, and the detail view behind one of
them — job role, Org Unit assignments and skills. Readable by any approved
Account regardless of their own Org Unit grants: a plant directory is not a
secret, and Org Unit scope decides where an Account may act, not who it may
know about.
_Avoid_: Employee list, staff directory, org chart

**Accounts Screen**:
The listing of every Account on the plant — pending ones included — what each
holds, and whether it can sign in. Where the Directory answers "who works
here", the Accounts Screen answers "who can sign in and what may they reach":
the two lists can disagree, since most of a plant cannot sign in at all and an
administrator need not be an Employee. Reached only by an administrator.
_Avoid_: Directory (that lists Employees, not Accounts), user list, admin panel

**Account**:
What lets somebody sign in and act. An Account carries the role that says what
kind of work they may do, and the Org Units it may be done in — a supervisor on
one line is not a supervisor of the Site. At most one Account per Employee, and
an administrator need not be an Employee at all.
_Avoid_: User, login, profile, identity (an identity is what the sign-in
provider holds; the Account is what this Platform grants)

**Permission**:
One thing an Account may do, named by a code the Platform's own code checks
against — `MTN_WORK_ORDERS_CHANGE`, `ADM_ROLES_CHANGE`. A Permission is not
something an administrator invents: the catalogue is written in code and offered
read-only, so a code means the same thing on every deployment. It answers *what*
an Account may do; a Grant answers *where*.
_Avoid_: Privilege, right, capability, scope (a scope is where, not what),
authorization object (SAP's own word, not this Platform's)

**Role**:
A named group of Permissions with a code of its own (`ROLE_STORE_ROOM`) — the
unit an administrator edits and assigns. Editing what a Role carries changes it
for everybody holding the Role, on their next request. An Account holds Roles
three ways: the default group every Account has, the Role its own account role
earns automatically, and the ones an administrator assigned it. A Role is retired
with `is_active = false`, never deleted, because a Role that was held is history.
_Avoid_: Group, permission set, profile (SAP's generated profile is a different
thing), permission (a Role carries Permissions; it is not one)

**Default group**:
The one Role every Account holds without being assigned anything —
`ROLE_STANDARD`. It is what makes the Platform usable the moment an Account is
admitted: the Directory, the registers every Account reads, and raising a
Concern or a Request. Exactly one Role may be the default, and it is edited like
any other.
_Avoid_: Base role, everyone role, built-in permission

**Approval**:
An administrator admitting a person to the Platform and deciding which Org Units
they may work in. Signing in successfully is not admission: until Approval the
Account exists and can do nothing. With several Sites, Approval is where a
person's plant is decided, so it is a deliberate act rather than a flag.
Admitting a person is also where an administrator decides which Employee they
are, when the two are the same person.
_Avoid_: Activation, verification, registration, onboarding

**Grant**:
The record that an Account may work in one Org Unit, at one of two levels: view,
or view and edit. A Grant reaches downward, so one on a department covers every
line beneath it, and an Account holds exactly the Grants its last Approval gave
it — Approval sets the whole set at once, replacing what was there before, never
adding to it. This is the record Account, Approval and Entry point each already
gesture at. A Grant may also carry Quality authority or Safety authority — each
separate from its level and from the other — and both are set and replaced
along with the rest of the set.
_Avoid_: Permission, scope (scope is the reach a Grant produces, not the record),
access

**Job role**:
What an Employee does — fitter, welder, line leader. Defined once and shared
by every Site (ADR-0005's shared catalogue), never scoped to one, so the same
role means the same thing wherever it is held.
_Avoid_: Position, title, job code, grade

**Assignment**:
The record of an Employee working at one Org Unit, as one job role, from one
date. A transfer never edits an Assignment in place: the open one is closed
with an end date and a new one is opened, so both remain and an Employee's
history stays answerable.
_Avoid_: Placement, posting, allocation, transfer (a transfer is the act; an
Assignment is what it produces)

### Attendance

**Attendance sheet**:
One record per shift instance, confirming who worked it and for how long.
Pre-filled from the crew roster — the Org Unit roster when the shift has no
crew — so a normal shift takes one tap to confirm; the supervisor's own work
is marking the exceptions. Confirmation (`confirmed_at`,
`confirmed_by_account_id`) is its own fact and is never inferred from the
rows a sheet holds, because "everyone on the roster was absent" and "nobody
has filled this in" must stay different states.
_Avoid_: Timesheet, clock-in (both name a device or a payroll record; this is
neither), roster (that is what a sheet starts from, not what it is)

**Worked hours**:
The minutes an Employee is confirmed to have actually worked a shift. A
sheet's pre-filled default is the shift's duration minus its breaks; the
supervisor corrects it for a late arrival, an early finish or overtime.
Every Employee's worked hours count toward it, whatever their
`employment_type` — the plant supervises their work day to day whether they
are permanent, temporary, agency, contractor or apprentice.
_Avoid_: Scheduled hours (the shift's own duration, before any correction),
clock time, paid hours (a payroll question this Platform does not answer)

**Exposure hours**:
Worked hours, summed over a window and an Org Unit subtree, read as the
denominator `SAF_TRIR` and `SAF_LTIFR` divide by rather than as a cost.
Because it is a sum of Worked hours across every confirmed shift in the
window, a past shift within that window with no confirmed Attendance sheet
leaves the sum incomplete, which is why an unconfirmed shift makes the rate
`no_data` rather than silently understating it.
_Avoid_: Man-hours, FTE hours

**Leave request**:
An Employee's request for a run of calendar days off, naming an absence reason
that is marked requestable. It starts pending and is approved or rejected by
whoever holds an edit Grant reaching the Org Unit the Employee worked at when
they asked, or cancelled by the one who submitted it (or the Employee) while
still pending. Nobody decides their own, an administrator included. It is
readable only by the people who may act on it, because its note may carry
health detail, which makes it an exception to the open Employee directory.
_Avoid_: Ticket, leave application, time-off request, holiday request,
absence request

### Training

**Training record**:
One occasion of training delivered — what it was, the day it was given, how
long it lasted, who gave it and what it was for, with the Employees who
attended it listed one by one. It is the record HR files rather than the
printed sheet, and every Trainee on it confirms their own attendance, so a
record is fully confirmed only once the last of them has and a partly
confirmed one is an ordinary state rather than a write still in progress.
_Avoid_: Training session (a Training record is one occasion already, so the
qualifier adds nothing), course, class (both name a reusable thing several
occasions share, which this is not), training log, form (that is the printed
document, not the record)

**Trainee**:
An Employee listed on a Training record as having been trained by it, and
whose own confirmation is what closes their line on it. A Trainee need not
hold an Account — most of a plant cannot sign in — so confirming follows the
person rather than a sign-in, and an Employee can be a Trainee on a record
they were never asked about only if they are taken off it. The Signature on
their line is theirs alone — the one they keep, or one drawn as they answer.
_Avoid_: Attendee, participant, student, learner (what the record states is
that they were trained, not that they learned anything)

### Assessment

**Assessment**:
One occasion of checking whether an Employee knows a process — a paper of 10 or
15 Questions drawn at random from that process's Question bank, assigned to a
group of Employees, sat under a time limit, submitted and marked. It keeps the
score, who sat it and who marked it; nothing about it is taught.
_Avoid_: check (the Action log's PDCA phase), quiz, exam, test, evaluation,
verification, certification, training

**Question**:
One item in a process's Question bank — one sentence about how the work is done,
three Options, exactly one correct, and an optional explanation shown after
marking. It belongs to one Org Unit: any Assessment of that process may draw it.
_Avoid_: item, MCQ, card, prompt

**Option**:
One of the three answers a Question offers, lettered A, B, C, and frozen onto the
paper it is drawn onto. There are always three.
_Avoid_: answer (what a candidate records), choice, distractor

**Other answer**:
What a candidate writes when none of the three Options fits ("Khác: ghi câu trả
lời của bạn"). It is not a fourth Option but a typed sentence, never
auto-scored, read by a Marker, and kept even when no point is awarded, because
"no answer fitted" is the point of it.
_Avoid_: free text, comment, note, essay, override

**Attempt**:
One Employee's sitting of one Assessment — the paper drawn for them, when it
started, the deadline the server set, every Answer and the score. An Assessment
allows one Attempt per Employee by default and at most three; each is numbered,
and the latest marked one counts.
_Avoid_: try, run, session, submission, sitting (what happens during an Attempt)

**Answer**:
One line of an Attempt — the Option chosen, the Other answer typed, or nothing if
left blank. Saved as given, so a lost connection costs nothing.
_Avoid_: response, reply, entry

**Marking**:
The Marker's pass over a submitted Attempt — confirming the machine's score,
awarding or refusing the point on each Other answer, recording a note. It makes a
score final and visible, and is the only place a human decides a number.
_Avoid_: review (the KPI Review owns it), verification, grading, scoring, sign-off

**Marker**:
The person who marks an Attempt — a Team Leader or above holding the marking
permission at the process. Their Account is recorded on the Attempt, so who
marked it is a stored fact, not a memory.
_Avoid_: reviewer, assessor, examiner, judge

### The work

**Asset**:
The machine, cell, tool or utility that work is done on. An Asset sits at
exactly one Org Unit, and that placement is what decides who may work on it —
scope follows the Asset, never the job. That placement can be corrected, and the
work already recorded against the Asset keeps the Org Unit it was raised at.
Assets nest, so a gearbox belongs to the press it is fitted to, and
"everything on this line" reaches the components beneath it.
_Avoid_: Equipment, machine (one kind of Asset), item, resource, tag

**Request**:
What anyone on the floor asks maintenance for, before there is a work order —
a machine acting up, something that needs looking at, raised by whoever
noticed it. Maintenance may accept it or decline it; accepting produces a work
order that still points back to the request that asked for it, so the person
who raised it can follow it through to the job. A request commits maintenance
to nothing: until it is accepted, it is an ask and no more.
_Avoid_: Ticket, complaint, maintenance request, work order (a request is not
yet one)

**Work order**:
The job maintenance commits to doing on an Asset: raised, assigned to somebody,
worked, and completed. A work order is not a request — a request is what anyone
on the floor asks for and maintenance may decline; the work order is the
commitment that follows one, or that maintenance raises for itself. What it
records on completion, above all when the work started and ended, is how long
the repair itself took — one half of the reliability numbers, the other being
how long the machine was down.
_Avoid_: Ticket, job card, task (a task is one step inside a work order),
maintenance request (that is what precedes it)

**Breakdown**:
A machine stopping unplanned. It bypasses the request-and-decline path
entirely, because the machine is already stopped rather than something
somebody is asking maintenance to look at — it produces both a record of the
stoppage and the work order that fixes it, together, rather than the one
waiting on the other.
_Avoid_: Failure, fault, incident, unplanned stop (use Breakdown)

**Downtime**:
The period a machine was not running — what availability is measured from,
and the span between one stoppage and the next. It is not the same length as
the work order's own duration, which is how long the repair took: a
job can take longer than the stoppage, if nobody gets to it right away, or the
stoppage can outlast the job, if the machine is back running before the work
order raised against it is finished.
_Avoid_: Stopped time, outage, breakdown (a breakdown is one cause of
downtime, not the period itself)

**Job plan**:
The reusable description of how a recurring job is done — the steps it takes
and what it requires — kept once and used every time that job comes around
again. It is distinct from the work order that carries it out: the job plan is
the instructions, the work order is one particular occasion of following
them.
_Avoid_: SOP, checklist, work instruction, template

**PM schedule**:
What raises a work order before something breaks, rather than in response to
one. Elapsed time and accumulated use are two different mechanisms sharing
this one word — one raises on a calendar, the other on running hours or a
cycle count — and a PM schedule may run on either.
_Avoid_: Preventive maintenance (that is the kind of work it produces, not the
schedule itself), maintenance plan, recurring work order

**Part**:
A stocked item consumed doing a job, drawn from stock when it is booked
against a work order. A part is not an Asset: it is consumed and gone, where
an Asset is what work keeps being done on.
_Avoid_: Spare, material, stock item, component (that is a nested Asset, not
something consumed)

**CAPA**:
A corrective and preventive action: the investigation opened when something
went wrong badly enough to need a root cause and a fix that holds. A CAPA is
opened on a Concern, never beside one — the Concern stays the problem and its
Containments, Countermeasures and Preventive actions are the CAPA's actions,
while the CAPA adds the team, the root-cause analysis and the verification that
the fix held. A quality engineer decides to open one; nothing opens one by
itself. A CAPA is raised from a quality escape, a customer complaint, a
supplier non-conformance, a safety incident, or from nothing at all — so it
belongs to no one Module and is owned by none. Which Module the problem
surfaced in and which Module does the fixing are independent of each other, the
same way a KPI's Module and its Pillar are. One CAPA answers one Concern; a
cause shared across Org Units is answered by escalating the Concern, not by
linking several to one CAPA. A CAPA closes only when a root cause is confirmed
for both why it happened and why it was not detected, its Concern is closed, and
someone holding Quality authority other than its team lead has verified, some
time later, that the problem has not come back.
_Avoid_: Corrective action (that is one half of it), 8D (that is one method of
running one), ticket, issue

### Quality

**Non-conformance**:
Product found not to meet its requirement, recorded where it was found: what was
wrong, how much of it, and what was done with it. A Non-conformance records the
bad product, not the problem behind it — a Concern is raised from one only when
someone decides the cause needs solving, so a Non-conformance may have no
Concern and one Concern may answer several Non-conformances. It always names the
Product, and it is finished once its whole quantity has a Disposition, whether or
not the cause has been answered. The quantity found may grow as the product is
sorted but never shrinks, and may be recorded by an Employee on a floor device.
A Non-conformance is entered in the app, which is its source of truth for it;
the plant's historic log was imported into it once, by a one-off script, and is
never imported again.
Its severity starts at its Defect code's own; whoever records it may raise that,
and only Quality authority may lower it.
_Avoid_: Quality issue, defect (that is what a Defect code names), reject, NC
report, NCR (that is a supplier non-conformance)

**Product**:
What the plant makes, kept in one catalogue shared by every Site and maintained
by an administrator. A lot is not a Product; it is a reference recorded against
one.
_Avoid_: Item, part (that is consumed doing maintenance), SKU, material

**Quality authority**:
The standing to decide about nonconforming product and its cause in an Org Unit:
grant a Concession, reopen a Non-conformance, open a CAPA, verify one held. It
is held on a Grant, so it reaches downward like the Grant does and belongs to a
place rather than a job title — an engineer with it on Line 2 has none on Line 5.
_Avoid_: Quality engineer (a job, not the authority), QA role, approver

**Defect code**:
The kind of thing found wrong on a Non-conformance, chosen from one list shared
by every Site and maintained by an administrator, so the same failure carries
the same code wherever it happens. Each code carries the severity a
Non-conformance recorded against it starts at.
Codes form a tree, so "every dimensional defect" is a single question.
_Avoid_: Defect type, failure mode, reason code, category (that is a grouping of
codes, not a code)

**Disposition**:
The decision about what happens to a Non-conformance's product — scrap, rework,
use as is, or return to the supplier — for some or all of its quantity. A
Non-conformance is dispositioned in parts as the product is sorted, and is not
finished while any of it is undecided.
_Avoid_: Decision, outcome, resolution, MRB result

**Concession**:
A Disposition to use nonconforming product as it is. Unlike scrap or rework it
accepts the product rather than dealing with it, so only a quality engineer may
grant one and their name stays on the record.
_Avoid_: Deviation (that is permission granted before the product is made),
waiver, use-as-is approval

**Picture**:
A photograph of the problem, kept against the Non-conformance or the Customer
complaint it belongs to and shown on that record's own Screen with an optional
caption. A defect is visual — "flash on the mating face" means something only to
someone who can see the face — so a Picture is the part of the record the words
cannot carry. It is bounded on purpose: JPEG, PNG or WebP, at most 5 MiB, no
longer than 1600 px on its longest edge, and held in the Platform's own
database. It is not a document and not a file store.
_Avoid_: Image, photo, attachment, document, upload

**Slide show**:
The Quality issues chosen for one Site, played on a screen on the floor one
Picture at a time, for as long as somebody leaves it running. It is a chosen set
rather than a report: a person puts an issue on the wall from its register or its
own Screen, and sets the order from the show itself. An issue with no Picture
cannot be chosen, because a slide is a Picture.
_Avoid_: Slideshow, slides, carousel, kiosk mode, display board

### Safety

**Safety incident**:
Something that went wrong, recorded where it happened — the kind of event,
its place on the Severity level ladder, who was hurt if anyone, and what was
done about it right away. Every Safety incident names its reporter: an
Account, or an Employee identified at the shared floor device by their number
and PIN (ADR-0016). A record nobody can be traced back to cannot be followed
up, and the person who reported it cannot be told what was done about it.
_Avoid_: Near miss (that is one value each of Incident type and Severity
level, not a word for every incident), accident, safety report, incident
report

**Incident type**:
What kind of event a Safety incident was — an injury, a near miss, property
damage, an environmental release, a fire, an ergonomic event, or a security
event. It answers a different question from Severity level: the type says
what happened, the ladder says what it cost a person, so a fire that hurt
nobody is type `fire` sitting on the ladder's no-injury rung, exactly where a
near miss also sits. It is the field "near misses reported" counts, which is
why keeping the two apart matters.
_Avoid_: Using it interchangeably with Severity level (a `near_miss` incident
type and the ladder's `near_miss` rung answer different questions), severity,
category

**Severity level**:
The worst actual outcome an incident produced, **to a person**, placed on
the fixed ladder the injury rates are built on. Its bottom rung is spelled
`near_miss` in the schema and cannot be respelled, but it means **no
injury** — which is also where a damage-only fire honestly sits, since
nobody was hurt by either. What kind of event occurred — an injury, a near
miss, property damage, an environmental release, a fire — is a separate
field, Incident type, and Incident type is what "near misses reported"
counts, not this one.
_Avoid_: Reading the bottom rung as "this was a near miss" (it says nobody
was hurt, not what kind of event this was), using the ladder to mean how
serious the event felt (that question belongs to Severity potential, asked
of an observation, not to this field), severity

**Recordable**:
Whether an incident counts toward the plant's injury rate. Derived from the
Severity level — medical treatment and worse — and never ticked by hand,
because recordability follows a fixed rule and a hand-maintained flag is how
injury rates end up understated without anyone intending it.
_Avoid_: Reportable, a recordable incident (Recordable is a derived flag on
an incident, not a kind of incident)

**Safety observation**:
What was seen before anything went wrong — a safe act, an unsafe act, or an
unsafe condition, under one category — recorded at the Org Unit it was seen
at. The leading indicator, and the only number on the Safety Pillar a team
can move this week, where an incident count is mostly zero and occasionally
catastrophic.
_Avoid_: Safety walk (that is the activity that produces observations, not
an observation itself), audit, inspection finding

**Severity potential**:
The worst credible outcome of what was observed, not what actually
happened. Ranking an observation by potential rather than by outcome is what
stops a safety walk turning into a tally of trip hazards: an unsafe act with
fatal potential outranks fifty pieces of loose housekeeping in the queue for
attention.
_Avoid_: Severity level (that ladder ranks an incident's actual outcome to a
person; this ranks a credible one), risk rating, likelihood

**Stop-work**:
Somebody stopping a job on their own authority. Rare, and the single
strongest signal that a plant's safety culture is real — which is why it is
flagged on an observation and counted on its own rather than filed as just
another unsafe condition.
_Avoid_: Work stoppage, shutdown, refusal

**Safety authority**:
The standing to classify an injury, set an incident's severity, record what
it cost and close it, in an Org Unit. Held on a Grant, so it reaches
downward and belongs to a place rather than a job title — the same shape
Quality authority takes, and independent of it.
_Avoid_: Safety officer (a job, not the authority), safety role, approver

### The action log

**Action**:
One thing somebody must do about something, recorded at the Org Unit it is about
and owned by whoever will do it. The kinds are what an Action is to a problem: a
**Concern** is the problem itself, a **Containment** stops its effect now, a
**Countermeasure** removes its cause, a Preventive action stops the same failure
appearing somewhere else, an Improvement raises the level, and a Routine action
answers nothing — order the gloves, chase the supplier. Every Action runs its own
PDCA cycle (see **Action phase**), a Concern's measures hang off it one level
deep, and an Action's number is its own Site's.
_Avoid_: Task (that is a step inside a Work order), item, to-do, ticket, issue,
countermeasure (that is one kind of Action, not the whole of one)

**Concern**:
The Action recording something found wrong, and the thing its measures answer.
Anyone on the floor may raise one where they found it, whether or not they hold a
Grant reaching that Org Unit: a concern is a report, not a decision. An open
Concern may be escalated to an Org Unit above the one it was raised at, and it
stays open where it goes — the Org Unit on the record is where the problem is,
never where it went.
_Avoid_: Problem (an internal word — say Concern), issue, defect (a defect is a
recorded non-conformance, a different thing), abnormality

**Containment**:
The Action that stops a Concern's effect now, and nothing more: clamp it, tag it,
rework the batch. A Containment is raised before the cause is known, which is the
point of it, and it is never the fix — an Action that removes the cause is a
Countermeasure, and a Concern recorded with only a Containment behind it was
contained rather than answered.
_Avoid_: Quick fix, temporary action, band-aid, immediate corrective action

**Countermeasure**:
The Action that removes a Concern's cause, chosen once the cause is known. The
word is deliberate: a fix that blames a person corrects nothing, and what a plant
changes is the process a person works in. A Concern with no Countermeasure behind
it cannot be closed, which is what makes the difference between a claim and a
record.
_Avoid_: Corrective action (the CAPA entry already avoids it, and the schema's
own `action_type` value is `countermeasure` for the same reason), solution, fix,
remedy

**Action phase**:
One step of an Action's current PDCA cycle — **Plan** names what will be
different and who owns it, **Do** is the work, **Check** measures the result and
records whether it held, **Act** names the standard that now holds it. Each phase
carries its own owner and due date, and a Check that found the countermeasure did
not hold opens the next cycle's Plan rather than ending the Action, so an Action
may be several cycles long with every one of them kept.
_Avoid_: Step (a step is what a Job plan and a Work order are made of), stage,
status (the Action's own status is the schema's five words, and it is not one of
these), PDCA stage

### Production

**Shift handover**:
The record a Section's outgoing Team Leader completes at the end of a shift
instance and the incoming Team Leader acknowledges: a line for each machine the
shift instance's own Downtime events flag, the numbers the shift closed on, the
abnormalities and change points the next shift inherits, and the actions carried
forward. One per Section per shift instance, and it is the transfer of
responsibility rather than a report about the shift.
_Avoid_: Shift report (a report is a read of the shift, not a transfer of
responsibility), shift log, handover sheet, turnover, briefing, end-of-shift
checklist

**Machine status line**:
One line of a Shift handover for one Asset in the Section: the state it was left
in, the reason when that state is not normal running, and what the incoming shift
must watch. There is one only for an Asset the shift instance's own Downtime
events flag — a machine that ran normally all shift has no line — so a line's
presence is the statement that something happened to that machine.
_Avoid_: Machine check, equipment row, asset entry, checklist item

**Change point**:
A condition the incoming shift will meet that differs from what the outgoing
shift had — a different person, machine setting, material lot or method —
recorded because a change in any of the four can worsen safety, quality, speed or
cost, and because the watch it triggers is the handover's job to start. Distinct
from an abnormality: a change point is expected and watched, an abnormality is
found and fixed.
_Avoid_: Variance, deviation (an abnormality is the deviation), variation

**Handover acknowledgement**:
The incoming Team Leader's own act of accepting the Section and the shift,
recorded with who and when, and never inferred from the handover having been
submitted. Until it happens the handover is unacknowledged, and it stays visible
on the board rather than being counted as received.
_Avoid_: Sign-off, acceptance (in prose it is fine; the record is the
acknowledgement), confirmation (an Attendance sheet is confirmed, a handover is
acknowledged)

**Carried action**:
An Action a Shift handover hands to the next shift, which every following
handover must disposition — carried, reassigned, or closed with the evidence that
closed it — rather than retype. Its age is counted in shifts, which is what
separates a countermeasure still being worked from one that has been pasted
along for a fortnight.
_Avoid_: Follow-up, pending item, open issue, outstanding task

**Output declaration**:
What a person produced in a shift instance, recorded by scanning the tems on the
boxes as they are finished: a carton's tem opens a carton, and each bag's tem
fills one of its bags. It is not the Shift handover — a declaration is what was
produced during the shift, the handover is the transfer of responsibility at its
end — and it is not a production count either, which measures a run over a
period. The boxes are the unit the floor itself counts. Every carton and bag is
credited to the Employee whose labour it is — that person's own Account when it is
linked to one, else the Employee named at the scan — and keeps the Account that
scanned it beside that, as the audit; a bag fills a carton credited to the same
Employee. A person whose Account is linked to their Employee declares output where they work: a Grant at the Section or at
any Org Unit inside it is enough, with or without write.
_Avoid_: Production report, output record, count (a count is a measurement of a
run), sản lượng (in code; it is the Output declaration)

**Carton**:
The box a production tem is printed for. Its tem prints the quantity the box
holds, and a bag holds 100 pcs unless the line says otherwise, so 2 000 pcs is
twenty bags: the carton is complete only once every one of them has been
scanned. Its own tem carries a serial beside the quantity, and that serial is
what tells one carton from the next.
A carton tem always prints more than a bag holds: a tem of 100 pcs or fewer is a
bag's, never a carton's, and the carton door refuses it.
_Avoid_: Box, case, pallet (a pallet holds cartons)

**Bag**:
One bag of a carton, with its own tem: the same mã and lô as the carton it came
out of, its own quantity, and its own serial. A bag's serial is unique — the same
bag scanned twice is a double count, not a correction.
_Avoid_: Sack, pack, bundle

**Big box**:
A carton whose one bag holds the whole carton, so its bag tem prints the same
quantity as the carton's and the carton completes on that single bag. It is the
operator's choice before the carton is opened, because the label carries no field
that says so; "full box" is the same thing under another name on the floor. A big
box still prints more than 100 pcs — a 100-pcs tem is a bag, even in a big box.
_Avoid_: Full box (say big box; the control's label may carry both words), jumbo,
bulk bag

**SAP output pool**:
The rows a Section's Team Leaders declared in SAP under their own Employee numbers,
read in place from the second database (ADR-0077) and waiting to be claimed by the
people who ran the machine. A pool is configured per Section: the Team Leaders'
Employee numbers, a work-centre prefix, and the days it is valid, whose end is the
cut-over to scanning. It exists only for the pilot until scanning replaces SAP
declarations.
_Avoid_: SAP import, SAP sync (nothing is copied), backlog

**SAP claim**:
One operator's claim of one row of the SAP output pool, credited to the Employee
linked to the Account that made it and to nobody else. A row has at most one live
claim; a Team Leader may remove or reassign it, and every act is logged. It can be
made the day after and for 3 Production days from the day the row was loaded.
When SAP later drops the row, the claim is void, never deleted. Its total is shown
apart from scanned output ("Từ SAP (đã nhận)") so nothing is counted twice.
_Avoid_: Confirmation (that is SAP's own key for the row), SAP output, take

**Hold window**:
How long the camera keeps the first symbol of a tem while the person moves the
phone to the other: 45 seconds (`TemCapture.holdWindow`), one named constant. A
symbol held for that long is dropped and the label restarts at step 1, so a half
read from one bag is never paired with the identity of another read a minute
later. Reading the held symbol again does not extend it.
_Avoid_: Timeout (say hold window; a timeout is a request's), session length

**Step 1/2, step 2/2, held half**:
The names the scan dialog gives a tem read one symbol at a time. **Step 1/2** asks
for the fields symbol (the large DataMatrix: mã, lô, quantity). **Step 2/2** asks
for the other symbol — the bag's identity symbol (the small DataMatrix, the Tem
serial) when the fields are held, the fields symbol when the identity was read
first. The symbol already read is the **held half**, shown with its mã, lô and
quantity (or serial) so a person sees it was taken. The tem is whole only when
both halves are present, in one frame or two, and is posted as one request;
neither half alone is ever accepted.
_Avoid_: Partial scan, first scan / second scan (say which half is held)

**Tem serial**:
The number an identity symbol prints on a tem, distinct from the tem's fields
(mã, lô, quantity). It is the only part of a tem that is unique to that printed
label, so it is what a scan is stored against and what makes a repeated scan
refusable.
_Avoid_: Label number, barcode, id (say which: the tem's serial)

### The numbers

**Pillar**:
One of the five KPI categories on the tier board: Safety, Quality, Cost,
Delivery and People. A Pillar is a heading the numbers report under, not a part
of the software. One Module feeds several Pillars.
_Avoid_: Module, area, category, SQDCP letter

**KPI**:
A number reported under a Pillar, calculated from the measurements Modules
record. Maintenance work yields MTBF under Delivery and parts cost under Cost —
which Module produced a KPI and which Pillar it reports under are independent.
_Avoid_: Metric, measure, indicator, stat

**KPI Target**:
What a KPI of the MTU catalogue is measured against, per grain — Daily, Weekly
or Monthly — in force from a date until the next entry for that KPI and grain.
Append-only, so a past period keeps the Target it was judged against; a typo is
corrected by a new entry for the same date, and the latest entry decides. Not the
Platform's own tier-board targets, which are a different set of numbers
(ADR-0055).
_Avoid_: scorecard, goal, quota, threshold, budget

**KPI Review**:
The daily human judgement of one KPI of the MTU catalogue: met, missed or not
measured, with the number the reviewer read off the chart and a note, which is
required when it was missed. Append-only, so a correction is a second Review for
the same day and the latest decides. It judges a number, not a person: what
checks whether an Employee knows a process is an Assessment.
_Avoid_: check-in, hit/miss, score, rating

### The interface

**Screen**:
A full destination with its own address — sign-in, the Directory, the Approval
queue. A Screen is what a person navigates to and can bookmark or link to; a
dialog, a card or a panel inside one is not a Screen.
_Avoid_: Page, view

**Destination**:
An entry in the Shell's sidebar — a Screen an Account can reach directly, named
for what a person does there (the Directory, the Approval queue). Every
Destination is a Screen; not every Screen is one, since sign-in and
awaiting-Approval are reached without ever being offered. Which Destinations an
Account is offered follows from the Permission code each one is guarded by
(ADR-0061); a Destination with no code is offered to every admitted Account.
_Avoid_: Menu item, tab, nav link

**Destination group**:
A heading the Shell files Destinations under — People, Maintenance, Insights,
Administration. A group is a label and nothing more: it has no address, cannot
be selected, and opens nothing, so a person still navigates only to
Destinations. Groups are named for the Module behind their Destinations rather
than for what a person does, which ADR-0020 records as a deliberate reversal of
issue #39's original rule; a flat list stopped being scannable at sixteen
entries. A group whose Destinations an Account's role all filter away renders
no heading.
_Avoid_: Section, category, nav header, Module (a group is named after one, but
a Module is the code seam, not the label)

**Shell**:
The persistent chrome around every Screen: the sidebar carrying the
destinations, the brand header, and the account footer with sign-out. The Shell
stays put while Screens change beneath it, which is why the current destination
is marked there and nowhere else.
_Avoid_: Layout, frame, chrome
