import 'dart:async';

import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/copy_and_paste/clipboard_service.dart';
import 'package:appflowy/shared/af_role_pb_extension.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_body.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_category_spacer.dart';
import 'package:appflowy/workspace/presentation/settings/widgets/members/invitation/invite_member_by_email.dart';
import 'package:appflowy/workspace/presentation/settings/widgets/members/invitation/invite_member_by_link.dart';
import 'package:appflowy/workspace/presentation/settings/widgets/members/workspace_member_bloc.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy/workspace/presentation/widgets/user_avatar.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';

class WorkspaceMembersPage extends StatefulWidget {
  const WorkspaceMembersPage({
    super.key,
    required this.userProfile,
    required this.workspaceId,
  });

  final UserProfilePB userProfile;
  final String workspaceId;

  @override
  State<WorkspaceMembersPage> createState() => _WorkspaceMembersPageState();
}

class _WorkspaceMembersPageState extends State<WorkspaceMembersPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<WorkspaceMemberBloc>(
      key: ValueKey((widget.workspaceId, widget.userProfile.id)),
      create: (context) => WorkspaceMemberBloc(
        userProfile: widget.userProfile,
        workspaceId: widget.workspaceId,
      )
        ..add(const WorkspaceMemberEvent.initial())
        ..add(const WorkspaceMemberEvent.getInviteCode()),
      child: BlocConsumer<WorkspaceMemberBloc, WorkspaceMemberState>(
        listener: _showResultDialog,
        builder: (context, state) {
          if (state.dataSyncRequired) {
            return SettingsBody(
              title: '人员管理',
              autoSeparate: false,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48.0),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FlowyText(
                          '当前云同步未启用。请启用云同步以使用人员管理功能。',
                          fontSize: 16,
                          color: Theme.of(context).textTheme.bodyMedium?.color,
                          textAlign: TextAlign.center,
                        ),
                        const VSpace(20),
                        OutlinedRoundedButton(
                          text: '启用数据同步',
                          onTap: () async {
                            try {
                              final uwState =
                                  context.read<UserWorkspaceBloc>().state;
                              bool isNonFreeMember = false;
                              final sub =
                                  uwState.currentSubscription?.subscription;
                              if (sub != null &&
                                  (sub.planCode?.isNotEmpty ?? false)) {
                                final planCode = sub.planCode!.toLowerCase();
                                // 服务端真实免费版 plan_code 是 "mfb"（此前误写成
                                // 字母顺序颠倒的 "fmb"，导致免费版用户的 planCode
                                // 'mfb' 永远匹配不上排除列表，被错误当作付费会员，
                                // 绕过了"云同步为会员专享"的限制）。
                                if (planCode != 'free' &&
                                    planCode != 'freeplan' &&
                                    planCode != 'mfb') {
                                  final end = uwState.currentSubscription
                                      ?.subscription?.endDate;
                                  if (end == null ||
                                      end.isAfter(DateTime.now())) {
                                    isNonFreeMember = true;
                                  }
                                }
                              } else if (uwState.workspaceSubscriptionInfo !=
                                  null) {
                                isNonFreeMember =
                                    uwState.workspaceSubscriptionInfo!.plan !=
                                        WorkspacePlanPB.FreePlan;
                              }

                              if (!isNonFreeMember) {
                                showToastNotification(
                                  type: ToastificationType.error,
                                  message: '云同步为会员专享，请先开通会员后启用。',
                                );
                                return;
                              }

                              context.read<UserWorkspaceBloc>().add(
                                    UserWorkspaceEvent.updateCloudSyncEnabled(
                                      enabled: true,
                                    ),
                                  );
                              showToastNotification(
                                message: '已请求启用数据同步，请稍候重试。',
                              );
                            } catch (e) {
                              Log.error('Failed to request enable sync: $e');
                              showToastNotification(
                                type: ToastificationType.error,
                                message: '无法启用数据同步，请联系管理员。',
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }
          return SettingsBody(
            title: '人员管理',
            // Enable it when the backend support admin panel
            // descriptionBuilder: _buildDescription,
            autoSeparate: false,
            children: [
              // Show loading indicator when fetching
              if (state.isLoading) ...[
                const SizedBox(
                  height: 200,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ] else ...[
                if (state.myRole.canInvite) ...[
                  const InviteMemberByLink(),
                  const SettingsCategorySpacer(),
                ],
                LayoutBuilder(
                  builder: (context, constraints) {
                    final title = Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          '成员',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 18,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${state.members.length}',
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(color: Theme.of(context).hintColor),
                        ),
                      ],
                    );
                    final search = TextField(
                      controller: _searchController,
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: '搜索姓名或联系方式',
                        hintStyle: const TextStyle(fontSize: 14),
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        prefixIconConstraints:
                            const BoxConstraints(minWidth: 34),
                        suffixIconConstraints:
                            const BoxConstraints(maxHeight: 34),
                        suffixIcon: _searchQuery.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清空搜索',
                                icon: const Icon(Icons.close, size: 16),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              ),
                        filled: true,
                        fillColor: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.04),
                        border: OutlineInputBorder(
                          borderSide: BorderSide.none,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 11,
                        ),
                      ),
                      onChanged: (value) => setState(
                        () => _searchQuery = value.trim().toLowerCase(),
                      ),
                    );
                    final narrow = constraints.maxWidth < 490;
                    return Column(
                      children: [
                        Row(
                          children: [
                            title,
                            const Spacer(),
                            if (!narrow)
                              SizedBox(
                                width: constraints.maxWidth < 600 ? 200 : 244,
                                child: search,
                              ),
                            if (state.myRole.canInvite) ...[
                              const SizedBox(width: 10),
                              const InviteMemberByEmail(),
                            ],
                          ],
                        ),
                        if (narrow) ...[const SizedBox(height: 12), search],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 18),
                if (state.members.isNotEmpty)
                  MemberRoleTable(
                    key: ValueKey((widget.workspaceId, widget.userProfile.id)),
                    workspace: widget.workspaceId,
                    workspaceName: context
                            .watch<UserWorkspaceBloc>()
                            .state
                            .currentWorkspace
                            ?.name ??
                        '—',
                    members: state.members,
                    query: _searchQuery,
                    userProfile: widget.userProfile,
                    myRole: state.myRole,
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24.0),
                    child: Column(
                      children: [
                        const SizedBox(height: 20),
                        FlowyText(
                          '无法加载成员或当前没有成员。',
                          fontSize: 14,
                          color: Theme.of(context).textTheme.bodyMedium?.color,
                        ),
                        const VSpace(12),
                        Wrap(
                          spacing: 12,
                          children: [
                            OutlinedRoundedButton(
                              text: '重试',
                              onTap: () {
                                context.read<WorkspaceMemberBloc>().add(
                                      const WorkspaceMemberEvent
                                          .getInviteCode(),
                                    );
                                context.read<WorkspaceMemberBloc>().add(
                                      const WorkspaceMemberEvent
                                          .getWorkspaceMembers(),
                                    );
                              },
                            ),
                            // "去设置" removed per UX: guide user to enable cloud sync directly.
                            OutlinedRoundedButton(
                              text: '启用数据同步',
                              onTap: () async {
                                try {
                                  // Request enabling cloud sync via UserWorkspaceBloc
                                  context.read<UserWorkspaceBloc>().add(
                                        UserWorkspaceEvent
                                            .updateCloudSyncEnabled(
                                          enabled: true,
                                        ),
                                      );
                                  showToastNotification(
                                    message: '已请求启用数据同步，请等待后台生效后重试。',
                                  );
                                } catch (e) {
                                  Log.error(
                                    'Request to enable cloud sync failed: $e',
                                  );
                                  showToastNotification(
                                    type: ToastificationType.error,
                                    message: '无法启用数据同步，请在服务器端检查配置或联系管理员。',
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  void _showResultDialog(BuildContext context, WorkspaceMemberState state) {
    final actionResult = state.actionResult;
    if (actionResult == null) {
      return;
    }

    final actionType = actionResult.actionType;
    final result = actionResult.result;

    // only show the result dialog when the action is WorkspaceMemberActionType.add
    if (actionType == WorkspaceMemberActionType.addByEmail) {
      result.fold(
        (s) {
          showToastNotification(
            message:
                LocaleKeys.settings_appearance_members_addMemberSuccess.tr(),
          );
        },
        (f) {
          Log.error('add workspace member failed: $f');
          final message = f.code == ErrorCode.WorkspaceMemberLimitExceeded
              ? LocaleKeys.settings_appearance_members_memberLimitExceeded.tr()
              : LocaleKeys.settings_appearance_members_failedToAddMember.tr();
          showDialog(
            context: context,
            builder: (context) => NavigatorOkCancelDialog(message: message),
          );
        },
      );
    } else if (actionType == WorkspaceMemberActionType.inviteByEmail) {
      result.fold(
        (s) {
          showToastNotification(
            message:
                LocaleKeys.settings_appearance_members_inviteMemberSuccess.tr(),
          );
        },
        (f) {
          Log.error('invite workspace member failed: $f');
          final message = f.code == ErrorCode.WorkspaceMemberLimitExceeded
              ? LocaleKeys.settings_appearance_members_inviteFailedMemberLimit
                  .tr()
              : LocaleKeys.settings_appearance_members_failedToInviteMember
                  .tr();
          // Show a plain dialog without forcing upgrade action.
          showDialog(
            context: context,
            builder: (context) => NavigatorOkCancelDialog(message: message),
          );
        },
      );
    } else if (actionType == WorkspaceMemberActionType.generateInviteLink) {
      result.fold(
        (s) async {
          showToastNotification(
            message: LocaleKeys
                .settings_appearance_members_generatedLinkSuccessfully
                .tr(),
          );

          // copy the invite link to the clipboard
          final inviteLink = state.inviteLink;
          if (inviteLink != null) {
            await getIt<ClipboardService>().setPlainText(inviteLink);
            Future.delayed(const Duration(milliseconds: 200), () {
              showToastNotification(
                message: LocaleKeys.shareAction_copyLinkSuccess.tr(),
              );
            });
          }
        },
        (f) {
          Log.error('generate invite link failed: $f');
          showToastNotification(
            type: ToastificationType.error,
            message:
                LocaleKeys.settings_appearance_members_generatedLinkFailed.tr(),
          );
        },
      );
    } else if (actionType == WorkspaceMemberActionType.updateRole) {
      result.fold(
        (_) {},
        (_) => showToastNotification(
          type: ToastificationType.error,
          message: '笔记角色保存失败，请重试',
        ),
      );
    } else if (actionType == WorkspaceMemberActionType.removeByEmail) {
      result.fold(
        (s) {
          showToastNotification(message: '成员已删除');
        },
        (f) {
          // 错误已在 BLoC 内通过 showToastNotification 展示
        },
      );
    } else if (actionType == WorkspaceMemberActionType.resetInviteLink) {
      result.fold(
        (s) async {
          showToastNotification(
            message: LocaleKeys
                .settings_appearance_members_resetLinkSuccessfully
                .tr(),
          );

          // copy the invite link to the clipboard
          final inviteLink = state.inviteLink;
          if (inviteLink != null) {
            await getIt<ClipboardService>().setPlainText(inviteLink);
            Future.delayed(const Duration(milliseconds: 200), () {
              showToastNotification(
                message: LocaleKeys.shareAction_copyLinkSuccess.tr(),
              );
            });
          }
        },
        (f) {
          Log.error('generate invite link failed: $f');
          showToastNotification(
            type: ToastificationType.error,
            message:
                LocaleKeys.settings_appearance_members_resetLinkFailed.tr(),
          );
        },
      );
    }
  }
}

class MemberRoleTable extends StatefulWidget {
  const MemberRoleTable({
    super.key,
    required this.members,
    required this.workspace,
    required this.workspaceName,
    required this.query,
    required this.userProfile,
    required this.myRole,
    this.service = const FeatureRoleService(),
  });

  final List<WorkspaceMemberPB> members;
  final String workspace;
  final String workspaceName;
  final String query;
  final UserProfilePB userProfile;
  final AFRolePB myRole;
  final FeatureRoleService service;
  @override
  State<MemberRoleTable> createState() => _MemberRoleTableState();
}

class _MemberRoleTableState extends State<MemberRoleTable> {
  final _roles = <String, FeatureRoles>{};
  final _saving = <(String, WorkspaceFeature)>{};
  bool _failed = false;
  Timer? _timer;
  int _revision = 0;
  String get _user => widget.userProfile.id.toString();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void didUpdateWidget(MemberRoleTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.members.length != oldWidget.members.length ||
        widget.myRole != oldWidget.myRole) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_saving.isNotEmpty) return;
    final revision = ++_revision;
    try {
      final data = await widget.service.members(_user, widget.workspace);
      if (!mounted || revision != _revision) return;
      setState(() {
        _roles
          ..clear()
          ..addAll(data);
        _failed = false;
      });
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _failed = true);
    }
  }

  Future<void> _save(
    String uid,
    WorkspaceFeature feature,
    FeatureRole role,
  ) async {
    final key = (uid, feature);
    if (_saving.contains(key)) return;
    ++_revision;
    setState(() => _saving.add(key));
    try {
      await widget.service.update(_user, widget.workspace, uid, feature, role);
      if (!mounted) return;
      final previous = _roles[uid]!;
      _roles[uid] = (
        knowledge:
            feature == WorkspaceFeature.knowledge ? role : previous.knowledge,
        agent: feature == WorkspaceFeature.agent ? role : previous.agent,
        owner: previous.owner,
      );
    } catch (_) {
      if (mounted) {
        showToastNotification(
          type: ToastificationType.error,
          message: '角色保存失败，请重试',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _saving.remove(key));
        unawaited(_load());
      }
    }
  }

  static const _headings = ['用户', '工作区', '知识库角色', '笔记角色', '智能体角色', '操作'];
  Widget _columns(List<Widget> cells) => Row(
        children: [
          Expanded(flex: 3, child: cells[0]),
          Expanded(flex: 2, child: cells[1]),
          for (final i in [2, 3, 4])
            SizedBox(
              width: i == 3 ? 114 : 104,
              child: Align(alignment: Alignment.centerLeft, child: cells[i]),
            ),
          SizedBox(width: 44, child: Center(child: cells[5])),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final visible = widget.members
        .where(
          (member) =>
              widget.query.isEmpty ||
              member.name.toLowerCase().contains(widget.query) ||
              member.email.toLowerCase().contains(widget.query),
        )
        .toList();
    final heading = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    return LayoutBuilder(
      builder: (context, size) {
        final compact = size.maxWidth < 640;
        return Column(
          children: [
            if (_failed)
              TextButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('权限加载失败，点击重试'),
              ),
            const Divider(height: 1),
            if (!compact) ...[
              SizedBox(
                height: 40,
                child: _columns([
                  for (final label in _headings) Text(label, style: heading),
                ]),
              ),
              const Divider(height: 1),
            ],
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('没有匹配的成员'),
              ),
            for (final member in visible) ...[
              KeyedSubtree(
                key: ValueKey((member.uid, member.email)),
                child: _row(member, compact, heading),
              ),
              const Divider(height: 1),
            ],
          ],
        );
      },
    );
  }

  Widget _row(WorkspaceMemberPB member, bool compact, TextStyle heading) {
    final colors = Theme.of(context).colorScheme;
    final uid = member.uid.toString();
    final identifier = uid != '0'
        ? uid
        : member.email.isNotEmpty
            ? member.email
            : member.name;
    final self = uid != '0'
        ? uid == _user
        : member.email.isNotEmpty && member.email == widget.userProfile.email;
    final roles = _roles[uid];
    final owner = roles?.owner == true;
    final editable = widget.myRole.canUpdate && !self;
    final name = member.name.isEmpty ? member.email : member.name;
    Widget featureCell(WorkspaceFeature feature) {
      if (roles == null) return const Text('—');
      if (owner) return const Text('所有者');
      final role =
          feature == WorkspaceFeature.knowledge ? roles.knowledge : roles.agent;
      final label = feature == WorkspaceFeature.knowledge ? '知识库' : '智能体';
      return _RoleMenu<FeatureRole>(
        title: '$name的$label角色',
        value: role,
        choices: FeatureRole.values,
        label: (role) => role.label,
        hint: (role) => switch (role) {
          FeatureRole.none => '隐藏$label，禁止访问',
          FeatureRole.member => '可以使用，不能编辑',
          FeatureRole.admin =>
            feature == WorkspaceFeature.knowledge ? '可以创建、编辑和删除' : '可以创建和编辑',
        },
        saving: _saving.contains((uid, feature)),
        onChange: editable && !_failed && uid != '0'
            ? (value) => _save(uid, feature, value)
            : null,
      );
    }

    final cells = <Widget>[
      Row(
        children: [
          UserAvatar(
            iconUrl: member.avatarUrl,
            name: name,
            size: AFAvatarSize.s,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Tooltip(
              message: member.email.isEmpty ? name : member.email,
              child: Text(
                name,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Text(
          widget.workspaceName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      featureCell(WorkspaceFeature.knowledge),
      _RoleMenu<AFRolePB>(
        title: '$name的笔记角色',
        value: member.role,
        choices: const [AFRolePB.Owner, AFRolePB.Member, AFRolePB.Guest],
        label: (role) => role == AFRolePB.Owner ? '所有者' : role.description,
        onChange: editable
            ? (role) => context.read<WorkspaceMemberBloc>().add(
                  WorkspaceMemberEvent.updateWorkspaceMember(identifier, role),
                )
            : null,
      ),
      featureCell(WorkspaceFeature.agent),
      if (editable && roles != null && !owner)
        PopupMenuButton<String>(
          tooltip: '成员操作',
          icon: const Icon(Icons.more_horiz, size: 20),
          position: PopupMenuPosition.under,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'remove',
              child: Text('移出成员', style: TextStyle(color: colors.error)),
            ),
          ],
          onSelected: (_) => showCancelAndDeleteDialog(
            context: context,
            title: '移出成员',
            description: '确定要将「$name」移出当前工作区吗？',
            confirmLabel: '移出成员',
            onDelete: () {
              if (mounted) {
                context.read<WorkspaceMemberBloc>().add(
                      WorkspaceMemberEvent.removeWorkspaceMemberByEmail(
                        identifier,
                      ),
                    );
              }
            },
            closeOnAction: true,
          ),
        )
      else
        const SizedBox.shrink(),
    ];
    return Material(
      color:
          self ? colors.onSurface.withValues(alpha: 0.025) : Colors.transparent,
      child: compact
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(flex: 2, child: cells[0]),
                      Expanded(child: cells[1]),
                      cells[5],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final i in [2, 3, 4])
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_headings[i], style: heading),
                              const SizedBox(height: 6),
                              cells[i],
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            )
          : SizedBox(height: 56, child: _columns(cells)),
    );
  }
}

class _RoleMenu<T> extends StatelessWidget {
  const _RoleMenu({
    required this.title,
    required this.value,
    required this.choices,
    required this.label,
    this.hint,
    this.saving = false,
    required this.onChange,
  });
  final String title;
  final T value;
  final List<T> choices;
  final String Function(T) label;
  final String Function(T)? hint;
  final bool saving;
  final ValueChanged<T>? onChange;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 14, color: colors.onSurface);
    if (onChange == null) return Text(label(value), style: style);
    return PopupMenuButton<T>(
      tooltip: title,
      enabled: !saving,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      constraints: BoxConstraints.tightFor(width: hint == null ? 148 : 212),
      onSelected: (role) {
        if (role != value) onChange?.call(role);
      },
      itemBuilder: (_) => [
        for (final role in choices)
          PopupMenuItem<T>(
            value: role,
            height: hint == null ? 40 : 56,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label(role), style: style),
                      if (hint != null)
                        Text(
                          hint!(role),
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (role == value)
                  Icon(Icons.check_rounded, size: 17, color: colors.primary),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: colors.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label(value),
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 5),
            if (saving)
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              )
            else
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}
