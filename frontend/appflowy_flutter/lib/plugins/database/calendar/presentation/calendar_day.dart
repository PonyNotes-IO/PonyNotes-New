import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/mobile/presentation/database/mobile_calendar_events_screen.dart';
import 'package:appflowy/plugins/database/application/row/row_cache.dart';
import 'package:calendar_view/calendar_view.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/size.dart';
import 'package:flowy_infra/theme_extension.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:universal_platform/universal_platform.dart';
import 'package:flowy_infra/platform_extension.dart';

import '../../grid/presentation/layout/sizes.dart';
import '../application/calendar_bloc.dart';
import 'calendar_day_content.dart';
import 'calendar_event_card.dart';

class CalendarDayCard extends StatelessWidget {
  const CalendarDayCard({
    super.key,
    required this.viewId,
    required this.isToday,
    required this.isInMonth,
    required this.date,
    required this.rowCache,
    required this.events,
    required this.onCreateEvent,
    required this.position,
  });

  final String viewId;
  final bool isToday;
  final bool isInMonth;
  final DateTime date;
  final RowCache rowCache;
  final List<CalendarDayEvent> events;
  final void Function(DateTime) onCreateEvent;
  final CellPosition position;

  @override
  Widget build(BuildContext context) {
    final hoverBackgroundColor =
        Theme.of(context).brightness == Brightness.light
            ? Theme.of(context).colorScheme.secondaryContainer
            : Colors.transparent;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return ChangeNotifierProvider(
          create: (_) => _CardEnterNotifier(),
          builder: (context, child) {
            final child = CalendarDayContent(
              date: date,
              isToday: isToday,
              isInMonth: isInMonth,
              mobile: PlatformInfo.isMobile,
              monthLabel: date.day == 1 && !PlatformInfo.isMobile
                  ? DateFormat('MMM ', context.locale.toLanguageTag()).format(date)
                  : '',
              child: events.isEmpty
                  ? null
                  : PlatformInfo.isMobile
                      ? const _EventIndicator()
                      : _EventList(
                          events: events,
                          viewId: viewId,
                          rowCache: rowCache,
                          constraints: constraints,
                        ),
            );

            return Stack(
              children: [
                GestureDetector(
                  onDoubleTap: () => onCreateEvent(date),
                  onTap: PlatformInfo.isMobile
                      ? () => _mobileOnTap(context)
                      : null,
                  child: Container(
                    decoration: CalendarDayContent.decoration(
                      context,
                      date,
                      lastColumn: const {
                        CellPosition.topRight,
                        CellPosition.bottomRight,
                        CellPosition.right,
                      }.contains(position),
                      lastRow: const {
                        CellPosition.bottom,
                        CellPosition.bottomLeft,
                        CellPosition.bottomRight,
                      }.contains(position),
                    ),
                  ),
                ),
                DragTarget<CalendarDayEvent>(
                  builder: (context, candidate, __) {
                    return Stack(
                      children: [
                        Container(
                          width: double.infinity,
                          height: double.infinity,
                          color:
                              candidate.isEmpty ? null : hoverBackgroundColor,
                          child: child,
                        ),
                        if (candidate.isEmpty && !PlatformInfo.isMobile)
                          NewEventButton(
                            onCreate: () => onCreateEvent(date),
                          ),
                      ],
                    );
                  },
                  onAcceptWithDetails: (details) {
                    final event = details.data;
                    if (event.date != date) {
                      context
                          .read<CalendarBloc>()
                          .add(CalendarEvent.moveEvent(event, date));
                    }
                  },
                ),
                MouseRegion(
                  onEnter: (p) => notifyEnter(context, true),
                  onExit: (p) => notifyEnter(context, false),
                  opaque: false,
                  hitTestBehavior: HitTestBehavior.translucent,
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _mobileOnTap(BuildContext context) {
    context.push(
      MobileCalendarEventsScreen.routeName,
      extra: {
        MobileCalendarEventsScreen.calendarBlocKey:
            context.read<CalendarBloc>(),
        MobileCalendarEventsScreen.calendarDateKey: date,
        MobileCalendarEventsScreen.calendarEventsKey: events,
        MobileCalendarEventsScreen.calendarRowCacheKey: rowCache,
        MobileCalendarEventsScreen.calendarViewIdKey: viewId,
      },
    );
  }

  bool notifyEnter(BuildContext context, bool isEnter) =>
      Provider.of<_CardEnterNotifier>(context, listen: false).onEnter = isEnter;
}

class _EventIndicator extends StatelessWidget {
  const _EventIndicator();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Theme.of(context).hintColor,
          ),
        ),
      ],
    );
  }
}

@visibleForTesting
class NewEventButton extends StatelessWidget {
  const NewEventButton({super.key, required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return Consumer<_CardEnterNotifier>(
      builder: (context, notifier, _) {
        if (!notifier.onEnter) {
          return const SizedBox.shrink();
        }

        return Padding(
          padding: const EdgeInsets.all(4.0),
          child: FlowyIconButton(
            onPressed: onCreate,
            icon: const FlowySvg(FlowySvgs.add_s),
            fillColor: Theme.of(context).colorScheme.surface,
            hoverColor: AFThemeExtension.of(context).lightGreyHover,
            width: 22,
            tooltipText: LocaleKeys.calendar_newEventButtonTooltip.tr(),
            radius: Corners.s6Border,
            decoration: BoxDecoration(
              border: Border.fromBorderSide(
                BorderSide(
                  color: Theme.of(context).brightness == Brightness.light
                      ? const Color(0xffd0d3d6)
                      : const Color(0xff59647a),
                  width: 0.5,
                ),
              ),
              borderRadius: Corners.s6Border,
              boxShadow: [
                BoxShadow(
                  spreadRadius: -2,
                  color: const Color(0xFF1F2329).withValues(alpha: 0.02),
                  blurRadius: 2,
                ),
                BoxShadow(
                  color: const Color(0xFF1F2329).withValues(alpha: 0.02),
                  blurRadius: 4,
                ),
                BoxShadow(
                  spreadRadius: 2,
                  color: const Color(0xFF1F2329).withValues(alpha: 0.02),
                  blurRadius: 8,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EventList extends StatelessWidget {
  const _EventList({
    required this.events,
    required this.viewId,
    required this.rowCache,
    required this.constraints,
  });

  final List<CalendarDayEvent> events;
  final String viewId;
  final RowCache rowCache;
  final BoxConstraints constraints;

  @override
  Widget build(BuildContext context) {
    final editingEvent = context.watch<CalendarBloc>().state.editingEvent;

    return Flexible(
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: true),
        child: ListView.separated(
          itemBuilder: (BuildContext context, int index) {
            final autoEdit =
                editingEvent?.event?.eventId == events[index].eventId;
            return EventCard(
              databaseController:
                  context.read<CalendarBloc>().databaseController,
              event: events[index],
              constraints: constraints,
              autoEdit: autoEdit,
            );
          },
          itemCount: events.length,
          padding: const EdgeInsets.fromLTRB(4.0, 0, 4.0, 4.0),
          separatorBuilder: (_, __) =>
              VSpace(GridSize.typeOptionSeparatorHeight),
          shrinkWrap: true,
        ),
      ),
    );
  }
}

class _CardEnterNotifier extends ChangeNotifier {
  _CardEnterNotifier();

  bool _onEnter = false;

  set onEnter(bool value) {
    if (_onEnter != value) {
      _onEnter = value;
      notifyListeners();
    }
  }

  bool get onEnter => _onEnter;
}
