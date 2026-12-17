import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/usecases/calendar.dart';
import '../../../../core/usecases/font_scaler_detector_and_adjuster.dart';
import '../../../../theme/custom_colors.dart';
import '../../../../theme/custom_typography.dart';
import '../../../diary/data/diary.dart';
import '../../../diary/domain/repository/diary_repository.dart';
import '../../../home/data/study.dart';

/// Paper and ink colours for the wall calendar, which has no match in
/// [CustomColors].
const Color calendarPaper = Color(0xFFFFFDF8);
const Color calendarGridLine = Color(0xFFE2DCCD);
const Color calendarOutsideMonth = Color(0xFFF4F1E8);

/// The dot drawn on [day], or null for no dot. Same rule as the study
/// calendar on the home page: days with a diary get a dot; upcoming days only
/// when a diary that day counts toward a study goal (optional diaries get
/// none); past days get a muted one.
Color? studyDayDotColor({
  required DateTime day,
  required DateTime today,
  required Map<DateTime, List<String>> events,
  required List<DiaryModel> diaries,
  required List<StudyModel> studies,
}) {
  final date = normalizeDate(day);
  if ((events[date] ?? const []).isEmpty) return null;
  if (date.isBefore(normalizeDate(today))) return CustomColors.greyLight;

  for (final diary in diaries) {
    if (normalizeDate(diary.start) != date) continue;
    final study = studies.where((s) => s.studyId == diary.studyID).firstOrNull;
    if (study == null) continue;
    if (study.goals.weekly >= 1 || study.goals.daily >= 1) {
      return CustomColors.productNormal;
    }
  }
  return null;
}

/// The study schedule drawn as a paper wall calendar pinned to the page.
///
/// It is a picture, not a date picker: the days can't be tapped or selected.
/// The only controls are the previous and next month arrows.
class StudyCalendarPicture extends StatefulWidget {
  /// Where diaries and studies come from. Defaults to the app's
  /// [DiaryRepository]; tests pass a fake so no database is needed.
  final DiaryRepository? repository;

  /// Today's date. Defaults to now; tests pin it.
  final DateTime? today;

  const StudyCalendarPicture({super.key, this.repository, this.today});

  @override
  State<StudyCalendarPicture> createState() => _StudyCalendarPictureState();
}

class _StudyCalendarPictureState extends State<StudyCalendarPicture> {
  late final DateTime today = normalizeDate(widget.today ?? DateTime.now());
  late final DiaryRepository repository =
      widget.repository ?? DiaryRepository();
  late final List<DiaryModel> diaries = repository.getAllDiaries();
  late final List<StudyModel> studies = repository.getAllStudies();
  late final Map<DateTime, List<String>> events = getCalendarEvents(diaries);
  int monthOffset = 0;

  DateTime get month => DateTime(today.year, today.month + monthOffset, 1);

  @override
  Widget build(BuildContext context) {
    final shown = month;
    final monthName = DateFormat.MMMM().format(shown);
    final days = _cells(shown);
    final dotted = days
        .where((d) =>
            d.month == shown.month &&
            studyDayDotColor(
                    day: d,
                    today: today,
                    events: events,
                    diaries: diaries,
                    studies: studies) ==
                CustomColors.productNormal)
        .map((d) => d.day)
        .toList();

    return AdaptiveTextScaleScope(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 14, 6, 0),
        child: Transform.rotate(
          angle: -1.2 * math.pi / 180,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
                decoration: BoxDecoration(
                  color: calendarPaper,
                  borderRadius: BorderRadius.circular(4),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x1A242424),
                        blurRadius: 2,
                        offset: Offset(0, 1)),
                    BoxShadow(
                        color: Color(0x24242424),
                        blurRadius: 22,
                        offset: Offset(0, 10)),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _header(shown, monthName),
                    const SizedBox(height: 8),
                    Semantics(
                      label: dotted.isEmpty
                          ? '$monthName ${shown.year}: no diaries scheduled'
                          : '$monthName ${shown.year}: diaries on '
                              '${dotted.map((d) => '$monthName $d').join(', ')}',
                      excludeSemantics: true,
                      child: _grid(shown, days),
                    ),
                  ],
                ),
              ),
              const Positioned(
                top: -12,
                left: 0,
                right: 0,
                child: Center(child: CalendarPin()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(DateTime shown, String monthName) {
    final arrowSize = getAdaptiveTextScaler(context).scale(24);
    Widget arrow(IconData icon, String tooltip, int step) => IconButton(
          tooltip: tooltip,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          color: CustomColors.productNormalActive,
          onPressed: () => setState(() => monthOffset += step),
          icon: Icon(icon, size: arrowSize),
        );

    return Row(
      children: [
        arrow(Icons.chevron_left_rounded, 'Previous month', -1),
        Expanded(
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  monthName.toUpperCase(),
                  style: CustomTypography()
                      .titleLarge(color: CustomColors.productNormalActive)
                      .copyWith(
                          fontWeight: FontWeight.w600, letterSpacing: 0.5),
                ),
              ),
              Text(
                '${shown.year}',
                style: CustomTypography()
                    .title(color: CustomColors.textSecondaryContent)
                    .copyWith(fontWeight: FontWeight.normal, letterSpacing: 2),
              ),
            ],
          ),
        ),
        arrow(Icons.chevron_right_rounded, 'Next month', 1),
      ],
    );
  }

  Widget _grid(DateTime shown, List<DateTime> days) {
    const line = BorderSide(color: calendarGridLine);
    final scaler = MediaQuery.textScalerOf(context);
    final dayStyle =
        CustomTypography().title(color: CustomColors.textNormalContent);
    final rowHeight =
        math.max(40.0, scaler.scale(dayStyle.fontSize ?? 14) + 26);

    Widget weekday(String name) => Container(
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration:
              const BoxDecoration(border: Border(right: line, bottom: line)),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                name,
                style: CustomTypography()
                    .bodyMedium(color: CustomColors.textSecondaryContent)
                    .copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1),
              ),
            ),
          ),
        );

    Widget cell(DateTime day) {
      final inMonth = day.month == shown.month;
      final dot = inMonth
          ? studyDayDotColor(
              day: day,
              today: today,
              events: events,
              diaries: diaries,
              studies: studies)
          : null;
      return Container(
        height: rowHeight,
        decoration: BoxDecoration(
          color: inMonth ? null : calendarOutsideMonth,
          border: const Border(right: line, bottom: line),
        ),
        child: !inMonth
            ? null
            : Stack(
                children: [
                  if (day == today)
                    const Positioned(
                      top: 0,
                      left: 0,
                      child: CustomPaint(
                          size: Size(28, 24), painter: _TodayRingPainter()),
                    ),
                  Positioned(
                    top: 3,
                    left: 5,
                    right: 2,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topLeft,
                      child: Text(
                        '${day.day}',
                        style: dayStyle.copyWith(
                          color: day.isBefore(today)
                              ? CustomColors.textTertiaryContent
                              : CustomColors.textNormalContent,
                        ),
                      ),
                    ),
                  ),
                  if (dot != null)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        key: ValueKey('dot-${day.day}'),
                        width: 9,
                        height: 9,
                        decoration:
                            BoxDecoration(color: dot, shape: BoxShape.circle),
                      ),
                    ),
                ],
              ),
      );
    }

    const names = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    final rows = <TableRow>[
      TableRow(children: names.map(weekday).toList()),
      for (var i = 0; i < days.length; i += 7)
        TableRow(children: days.sublist(i, i + 7).map(cell).toList()),
    ];

    return Container(
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: CustomColors.textNormalContent, width: 1.5),
          left: line,
        ),
      ),
      child: Table(children: rows),
    );
  }

  /// Every day shown for [shown]'s month: whole Monday-to-Sunday weeks.
  List<DateTime> _cells(DateTime shown) {
    final lead = (shown.weekday - DateTime.monday) % 7;
    final daysInMonth = DateTime(shown.year, shown.month + 1, 0).day;
    final count = ((lead + daysInMonth) / 7).ceil() * 7;
    return List.generate(
        count, (i) => DateTime(shown.year, shown.month, 1 - lead + i));
  }
}

/// A red pushpin holding the calendar page up.
class CalendarPin extends StatelessWidget {
  const CalendarPin({super.key});

  @override
  Widget build(BuildContext context) {
    return const ExcludeSemantics(
      child: CustomPaint(size: Size(22, 26), painter: _PinPainter()),
    );
  }
}

class _PinPainter extends CustomPainter {
  const _PinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 22, sy = size.height / 26;
    canvas.drawLine(
      Offset(11 * sx, 17 * sy),
      Offset(11 * sx, 25 * sy),
      Paint()
        ..color = const Color(0xFF8A8A8A)
        ..strokeWidth = 2 * sx
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(Offset(11 * sx, 9 * sy), 8 * sx,
        Paint()..color = CustomColors.warningActive);
    canvas.drawCircle(Offset(8 * sx, 6.5 * sy), 2.5 * sx,
        Paint()..color = const Color(0xFFFF8A96));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A loose, hand-drawn orange ring around today's date.
class _TodayRingPainter extends CustomPainter {
  const _TodayRingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-12 * math.pi / 180);
    canvas.drawOval(
      Rect.fromCenter(
          center: Offset.zero, width: size.width - 2, height: size.height - 4),
      Paint()
        ..color = CustomColors.yellowDark
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The key under the calendar: a blue dot means a diary is due that day.
class StudyCalendarLegend extends StatelessWidget {
  const StudyCalendarLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: const BoxDecoration(
              color: CustomColors.productNormal, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'At least one diary due that day',
            style: CustomTypography()
                .bodyLarge(color: CustomColors.textSecondaryContent),
          ),
        ),
      ],
    );
  }
}
