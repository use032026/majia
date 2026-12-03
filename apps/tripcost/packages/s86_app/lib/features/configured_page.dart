import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';
import 'market_pages.dart';
import 'agent_pages.dart';
import 'external_page.dart';
import 'customer_service_badge.dart';
import 'inbox_badge.dart';
import 'configured_card_support.dart';
export 'configured_card_support.dart' show openConfiguredItem;
import 'configured_vip_card.dart';
import 'configured_unlock_card.dart';
import 'funding_kyc.dart';
import 'level_change_notice.dart';

class ConfiguredPage extends StatefulWidget {
  const ConfiguredPage({
    super.key,
    required this.page,
    this.fallbackTitle = '',
    this.showNavigation = true,
    this.initialTabIndex = 0,
    this.pageTabToken,
    this.preferRootCards = false,
    this.onRefresh,
    this.scrollKey,
    this.backgroundHeightFactor,
    this.homeInbox = false,
  });
  final Map<String, dynamic> page;
  final String fallbackTitle;
  final bool showNavigation;
  final int initialTabIndex;
  final Object? pageTabToken;
  final bool preferRootCards;
  final RefreshCallback? onRefresh;
  final PageStorageKey<Object>? scrollKey;
  final double? backgroundHeightFactor;
  final bool homeInbox;
  @override
  State<ConfiguredPage> createState() => _ConfiguredPageState();
}

class _ConfiguredPageState extends State<ConfiguredPage> {
  late int selected = widget.initialTabIndex;
  @override
  void didUpdateWidget(covariant ConfiguredPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabIndex != widget.initialTabIndex ||
        oldWidget.pageTabToken != widget.pageTabToken) {
      selected = widget.initialTabIndex;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final configuredPage = asMap(
      configurationForCurrentCustomer(context, widget.page),
    );
    final nav = asMap(configuredPage['nav']);
    final navStyle = configuredNavigationStyle(nav);
    final tabs = navStyle.startsWith('tab_nav_') || navStyle.isEmpty
        ? asMaps(nav['tabs'])
        : <Map<String, dynamic>>[];
    final tabIndex = tabs.isEmpty ? 0 : selected.clamp(0, tabs.length - 1);
    final tabPage = tabs.isEmpty
        ? <String, dynamic>{}
        : asMap(tabs[tabIndex]['page']);
    final tabButtons = tabs.isEmpty
        ? const <Map<String, dynamic>>[]
        : configuredNavigationButtons(tabs[tabIndex]['buttons']);
    final activeButtons = tabButtons.isNotEmpty
        ? tabButtons
        : configuredNavigationButtons(nav['buttons']);
    final hasRootCards =
        widget.preferRootCards && configuredPage.containsKey('cards');
    final page = !hasRootCards && tabPage.containsKey('cards')
        ? tabPage
        : configuredPage;
    final cards = asMaps(page['cards']).where((card) {
      final style = configuredCardStyle(card);
      if ((style.startsWith('accountlist') || style == 'account_5') &&
          !state.loggedIn) {
        return false;
      }
      if (style.startsWith('banner') &&
          asMaps(asMap(configuredCardPayload(card))['items']).isEmpty) {
        return false;
      }
      return true;
    }).toList();
    final title = textValue(nav['title'], widget.fallbackTitle);
    final background = configuredBackgroundColor(
      context,
      configuredPage['bg_color'],
      Theme.of(context).scaffoldBackgroundColor,
      false,
    );
    final backgroundHeight = widget.backgroundHeightFactor;
    final content = ColoredBox(
      color: background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_themedImage(context, configuredPage, 'bg_image').isNotEmpty)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: S86Image(
                  _themedImage(context, configuredPage, 'bg_image'),
                  width: double.infinity,
                  height: backgroundHeight == null
                      ? null
                      : MediaQuery.sizeOf(context).height * backgroundHeight,
                  fit: backgroundHeight == null ? BoxFit.fitWidth : BoxFit.fill,
                ),
              ),
            ),
          Column(
            children: [
              if (widget.showNavigation &&
                  (navStyle.startsWith('nav_') ||
                      (navStyle.isEmpty &&
                          (nav.isNotEmpty || title.isNotEmpty))))
                ConfiguredNav(nav: nav, fallbackTitle: title),
              if (widget.showNavigation && tabs.isNotEmpty)
                Container(
                  height: configuredNavigationHeight(context),
                  color: configuredBackgroundColor(
                    context,
                    nav['bg_color'],
                    Colors.transparent,
                    false,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.only(left: 5),
                          itemCount: tabs.length,
                          itemBuilder: (context, index) {
                            final active = tabIndex == index;
                            final tab = tabs[index];
                            return InkWell(
                              key: ValueKey('configured-tab-$index'),
                              onTap: () {
                                setState(() => selected = index);
                                final destination = asMap(tab['page']);
                                final action = {
                                  ...tab,
                                  'router':
                                      tab['router'] ?? destination['router'],
                                  'link': tab['link'] ?? destination['link'],
                                };
                                if (_linkedNavigationAction(action)) {
                                  unawaited(
                                    openConfiguredItem(
                                      context,
                                      action,
                                      navigation: true,
                                    ),
                                  );
                                }
                              },
                              child: Container(
                                constraints: const BoxConstraints(minWidth: 60),
                                alignment: Alignment.centerLeft,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                child: Text(
                                  textValue(tab['title']),
                                  style: TextStyle(
                                    letterSpacing: 0,
                                    fontSize: _number(
                                      tab[active
                                          ? 'title_sel_font'
                                          : 'title_font'],
                                      14,
                                    ),
                                    fontWeight: configuredFontWeight(
                                      tab[active
                                          ? 'title_sel_weight'
                                          : 'title_weight'],
                                      FontWeight.normal,
                                    ),
                                    color: configuredColor(
                                      context,
                                      active
                                          ? 'var(--color-text)'
                                          : 'var(--color-text-2)',
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      for (final button in activeButtons)
                        ConfiguredNavAction(item: button, tabNavigation: true),
                      const SizedBox(width: 10),
                    ],
                  ),
                ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh:
                      widget.onRefresh ??
                      () async {
                        await state.refreshConfiguration();
                        if (state.loggedIn) await state.refreshUser();
                        if (mounted) setState(() {});
                      },
                  child: cards.isEmpty
                      ? LayoutBuilder(
                          builder: (_, constraints) => ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              SizedBox(
                                height: constraints.maxHeight - 1,
                                child: const EmptyView(),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          key: widget.scrollKey,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.only(
                            bottom: _number(state.schema['card_ver_gap'], 15),
                          ),
                          itemCount: cards.length,
                          itemBuilder: (context, index) => _ConfiguredCardGap(
                            gap: _number(state.schema['card_ver_gap'], 15),
                            child: ConfiguredCard(
                              key: ValueKey(
                                '${state.locale}-${cards[index]['code'] ?? index}-${state.loggedIn}',
                              ),
                              card: cards[index],
                            ),
                          ),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (!kIsWeb || !widget.homeInbox) return content;
    final inboxNavigation =
        widget.showNavigation &&
        (navStyle.startsWith('nav_') ||
            (navStyle.startsWith('tab_nav_') && tabs.isNotEmpty));
    return HomeInboxEntries(
      navigationConfigured: inboxNavigation,
      hasEntry:
          (inboxNavigation &&
              activeButtons.any((item) => _isInboxNavButton(context, item))) ||
          cards.any(
            (card) =>
                configuredCardStyle(card).startsWith('grid') &&
                terminalEntryForCurrentCustomer(context, card) == null &&
                asMaps(
                  asMap(configuredCardPayload(card))['items'],
                ).any((item) => isConfiguredInbox(context, item)),
          ),
      child: content,
    );
  }
}

double _number(dynamic value, double fallback) {
  final number = double.tryParse('$value');
  return number != null && number.isFinite ? number : fallback;
}

String configuredNavigationStyle(Map<String, dynamic> nav) =>
    textValue(nav['nav_style'] ?? nav['navStyle']);

double configuredNavigationHeight(BuildContext context) {
  final height = _number(AppScope.of(context).schema['navigation_height'], 44);
  return height > 0 ? height : 44;
}

List<Map<String, dynamic>> configuredNavigationButtons(dynamic value) =>
    asMaps(value).where((item) {
      if (num.tryParse(textValue(item['style'])) == 1) return false;
      return _linkedNavigationAction(item) ||
          textValue(item['icon']).isNotEmpty ||
          textValue(item['icon_dark']).isNotEmpty ||
          configuredNavigationSubActions(item).isNotEmpty;
    }).toList();

Map<String, dynamic> _navigationModel(Map<String, dynamic> item) =>
    asMap(item['routerModel'] ?? item['router_model']);

String configuredNavigationActionRouter(Map<String, dynamic> item) =>
    textValue(_navigationModel(item)['router'] ?? item['router']);

bool _linkedNavigationAction(Map<String, dynamic> item) =>
    configuredNavigationActionRouter(item).isNotEmpty ||
    textValue(_navigationModel(item)['link'] ?? item['link']).isNotEmpty;

List<Map<String, dynamic>> configuredNavigationSubActions(
  Map<String, dynamic> item,
) => asMaps(
  item['items'] ?? item['buttons'],
).where(_linkedNavigationAction).toList();

bool _isInboxNavButton(BuildContext context, Map<String, dynamic> item) {
  final children = configuredNavigationSubActions(item);
  return children.isEmpty
      ? isConfiguredInbox(context, item)
      : children.any((child) => isConfiguredInbox(context, child));
}

class ConfiguredNav extends StatelessWidget {
  const ConfiguredNav({super.key, required this.nav, this.fallbackTitle = ''});
  final Map<String, dynamic> nav;
  final String fallbackTitle;
  @override
  Widget build(BuildContext context) {
    final icon = _themedImage(context, nav, 'icon');
    final buttons = configuredNavigationButtons(nav['buttons']);
    return Container(
      height: configuredNavigationHeight(context),
      padding: const EdgeInsets.only(left: 15, right: 10),
      color: configuredBackgroundColor(
        context,
        nav['bg_color'],
        Colors.transparent,
        false,
      ),
      child: Row(
        children: [
          if (icon.isNotEmpty) ...[
            S86Image(icon, height: 24),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              textValue(nav['title'], fallbackTitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _number(nav['title_font'], 16),
                letterSpacing: 0,
                fontWeight: configuredFontWeight(
                  nav['title_weight'],
                  FontWeight.normal,
                ),
                color: configuredColor(context, nav['title_color']),
              ),
            ),
          ),
          for (final button in buttons) ConfiguredNavAction(item: button),
        ],
      ),
    );
  }
}

class ConfiguredNavAction extends StatelessWidget {
  const ConfiguredNavAction({
    super.key,
    required this.item,
    this.tabNavigation = false,
    this.compact = false,
  });
  final Map<String, dynamic> item;
  final bool tabNavigation, compact;
  @override
  Widget build(BuildContext context) {
    final router = configuredNavigationActionRouter(item);
    final app = AppScope.of(context);
    final hint = switch (router) {
      '/market/edit' => app.t('edit_options'),
      '/market/search' => app.t('search'),
      _ => '',
    };
    final dark = Theme.of(context).brightness == Brightness.dark;
    final icon = router == '/market/search'
        ? (dark
              ? 'assets/images/common/search_dark.svg'
              : 'assets/images/market/search.svg')
        : router == '/market/edit'
        ? 'assets/images/market/edit${dark ? '_dark' : ''}.svg'
        : _themedImage(context, item, 'icon');
    final children = configuredNavigationSubActions(item);
    final homeInbox = HomeInboxEntries.contains(context, navigation: true);
    Widget child = CustomerServiceUnreadDot(
      enabled:
          isConfiguredCustomerService(context, item) ||
          children.any((child) => isConfiguredCustomerService(context, child)),
      child: Container(
        constraints: BoxConstraints(minWidth: compact ? 23 : 34),
        margin: EdgeInsets.only(right: compact ? 5 : 0),
        padding: compact
            ? EdgeInsets.zero
            : EdgeInsets.symmetric(
                horizontal: icon.isEmpty ? 8 : 5,
                vertical: 5,
              ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon.isNotEmpty) S86Image(icon, width: 24, height: 24),
            if (textValue(item['title']).isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  textValue(item['title']),
                  style: TextStyle(
                    fontSize: _number(item['title_font'], 14),
                    color: configuredRawColor(context, item['title_color']),
                    fontWeight: configuredFontWeight(item['title_weight']),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (homeInbox && _isInboxNavButton(context, item)) {
      child = InboxUnreadDot(navigation: true, child: child);
    }
    if (children.isEmpty) {
      final action = InkWell(
        onTap: () => openConfiguredItem(context, item, navigation: true),
        child: child,
      );
      return hint.isEmpty ? action : Tooltip(message: hint, child: action);
    }
    return PopupMenuButton<int>(
      tooltip: textValue(item['title'], '更多'),
      color: const Color(0xff2f3340),
      surfaceTintColor: Colors.transparent,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      menuPadding: EdgeInsets.zero,
      onSelected: (index) =>
          openConfiguredItem(context, children[index], navigation: true),
      itemBuilder: (_) => [
        for (final (index, action) in children.indexed) ...[
          if (index > 0)
            const PopupMenuDivider(
              height: 1,
              thickness: 1,
              color: Color(0xff424553),
            ),
          PopupMenuItem<int>(
            value: index,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_themedImage(context, action, 'icon').isNotEmpty) ...[
                  S86Image(
                    _themedImage(context, action, 'icon'),
                    width: 24,
                    height: 24,
                  ),
                  if (textValue(action['title']).isNotEmpty)
                    const SizedBox(width: 8),
                ],
                if (textValue(action['title']).isNotEmpty)
                  Flexible(
                    child: Text(
                      textValue(action['title']),
                      style: tabNavigation
                          ? const TextStyle(color: Colors.white)
                          : TextStyle(
                              fontSize: _number(action['title_font'], 14),
                              fontWeight: configuredFontWeight(
                                action['title_weight'],
                              ),
                              color: configuredRawColor(
                                context,
                                action['title_color'],
                                Colors.white,
                              ),
                            ),
                    ),
                  ),
                if (isConfiguredCustomerService(context, action))
                  CustomerServiceUnreadDot.inline(context),
                if (homeInbox && isConfiguredInbox(context, action))
                  const InboxUnreadDot(),
              ],
            ),
          ),
        ],
      ],
      child: child,
    );
  }
}

class ConfiguredCard extends StatelessWidget {
  const ConfiguredCard({super.key, required this.card});
  final Map<String, dynamic> card;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final card = asMap(configurationForCurrentCustomer(context, this.card));
    if (terminalEntryForCurrentCustomer(context, card) != null) {
      return const SizedBox.shrink();
    }

    final style = configuredCardStyle(card);
    final payload = configuredCardPayload(card);
    final market =
        style.startsWith('market') ||
        style.startsWith('selfmarket') ||
        style.startsWith('hotmarket') ||
        style.startsWith('categorymarket');
    final data = market && payload is List
        ? <String, dynamic>{
            'symbols': payload.map((value) => '$value').join(','),
          }
        : asMap(payload);
    Widget child;
    if (style.startsWith('gap')) {
      return ColoredBox(
        color: configuredRawColor(context, data['color'], Colors.transparent),
        child: SizedBox(
          height: _number(
            data['height'] ?? card['height'],
            _number(state.schema['card_ver_gap'], 15),
          ),
          width: double.infinity,
        ),
      );
    }
    if (style == 'header_6') {
      return _ProfileHeader(style: style);
    }
    if (style.startsWith('header')) {
      child = _ProfileHeader(style: style);
    } else if (style.startsWith('balance')) {
      child = _BalanceCard(style: style, data: data);
    } else if (style.startsWith('accountlist') || style == 'account_5') {
      child = _AccountList2(modern: style == 'accountlist_2');
    } else if (style.startsWith('account')) {
      child = _AccountCard(data: data, style: style);
    } else if (style.startsWith('slip')) {
      child = _SlipCard(data: data, card: card);
    } else if (style.startsWith('banner') ||
        style.startsWith('textimgbanner')) {
      child = _ConfiguredBanner(data: data, card: card, style: style);
    } else if (style.startsWith('activityentry')) {
      child = _ActivityEntryCard(
        data: data,
        aspectRatio: _aspectRatio(card['aspect_ratio'], 0),
      );
    } else if (style.startsWith('invite_')) {
      child = ConfiguredInviteCard(config: card);
    } else if (style.startsWith('grid')) {
      child = _GridCard(
        data: data,
        style: style,
        titleColor: card['title_color'],
      );
    } else if (style.startsWith('list')) {
      child = _ConfiguredListCard(data: data, grid: style == 'list_2');
    } else if (style.startsWith('horse')) {
      child = _HeadlineCard(data: data, style: style);
    } else if (style.startsWith('ad')) {
      child = Stack(
        children: [
          InkWell(
            onTap: () => openConfiguredItem(context, data),
            child: S86Image(
              _themedImage(context, data, 'picture'),
              width: double.infinity,
              fit: BoxFit.fitWidth,
            ),
          ),
          _PictureOverlay(info: asMap(data['picture_info'] ?? data)),
        ],
      );
    } else if (style.startsWith('market') ||
        style.startsWith('selfmarket') ||
        style.startsWith('hotmarket') ||
        style.startsWith('categorymarket')) {
      child = MarketCardSection(
        style: style,
        payload: data,
        title: textValue(card['title']).isEmpty
            ? null
            : textValue(card['title']),
      );
    } else if (style.startsWith('newslist')) {
      child = _NewsCard(style: style, titleColor: card['title_color']);
    } else if (style.startsWith('vip')) {
      child = ConfiguredVipCard(data: data, style: style);
    } else if (style.startsWith('unlock')) {
      child = ConfiguredUnlockCard(data: data, style: style);
    } else if (style.startsWith('category')) {
      child = _LocalCategoryCard(payload: data);
    } else if (style.startsWith('web')) {
      final link =
          [data['link'], data['url'], card['link']]
              .map((value) => textValue(value))
              .where((value) => value.isNotEmpty)
              .firstOrNull ??
          '';
      final content = link.isEmpty
          ? const SizedBox.expand()
          : ExternalPage(
              key: ValueKey('${state.api.sessionGeneration}-$link'),
              url: link,
              embedded: true,
            );
      child = textValue(card['aspect_ratio']).isEmpty
          ? SizedBox(height: 150, child: content)
          : AspectRatio(
              aspectRatio: _aspectRatio(card['aspect_ratio'], 1.5),
              child: content,
            );
    } else {
      return const SizedBox.shrink();
    }
    final configuredRatio = _aspectRatio(card['aspect_ratio'], 0);
    if (configuredRatio > 0 &&
        (style.startsWith('grid') ||
            style.startsWith('list') ||
            style.startsWith('horse') ||
            style.startsWith('newslist'))) {
      child = AspectRatio(
        aspectRatio: configuredRatio,
        child: ClipRect(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: child,
          ),
        ),
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: _number(state.schema['card_hor_gap'], 10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
          _number(state.schema['card_corner'], 14),
        ),
        child: ColoredBox(
          color: configuredBackgroundColor(
            context,
            dark ? card['bg_color_dark'] ?? card['bg_color'] : card['bg_color'],
            Colors.transparent,
          ),
          child: KeyedSubtree(key: ValueKey(style), child: child),
        ),
      ),
    );
  }
}

String _themedImage(
  BuildContext context,
  Map<String, dynamic> item,
  String key,
) => configuredImage(context, item, key);
double _aspectRatio(dynamic value, double fallback) {
  final pieces = textValue(value).replaceAll('/', ':').split(':');
  if (pieces.length == 2) {
    final a = double.tryParse(pieces[0]), b = double.tryParse(pieces[1]);
    if (a != null && b != null && a.isFinite && b.isFinite && a > 0 && b > 0) {
      return a / b;
    }
  }
  final ratio = double.tryParse('$value');
  return ratio != null && ratio.isFinite && ratio > 0 ? ratio : fallback;
}

// 与源 flex gap 一致：异步过滤后高度为零的模块不留下双倍空隙。
class _ConfiguredCardGap extends SingleChildRenderObjectWidget {
  const _ConfiguredCardGap({required this.gap, required super.child});
  final double gap;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _ConfiguredCardGapRender(gap);
  @override
  void updateRenderObject(
    BuildContext context,
    _ConfiguredCardGapRender renderObject,
  ) {
    renderObject.gap = gap;
  }
}

class _ConfiguredCardGapRender extends RenderShiftedBox {
  _ConfiguredCardGapRender(this._gap) : super(null);
  double _gap;
  set gap(double value) {
    if (_gap != value) {
      _gap = value;
      markNeedsLayout();
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final content = child?.getDryLayout(constraints) ?? Size.zero;
    return constraints.constrain(
      Size(content.width, content.height + (content.height > 0 ? _gap : 0)),
    );
  }

  @override
  void performLayout() {
    child?.layout(constraints, parentUsesSize: true);
    final content = child?.size ?? Size.zero;
    final top = content.height > 0 ? _gap : 0.0;
    size = constraints.constrain(Size(content.width, content.height + top));
    if (child != null) {
      (child!.parentData! as BoxParentData).offset = Offset(0, top);
    }
  }
}

bool _trialBannerItem(Map<String, dynamic> item) =>
    RegExp(r'(?:^|[^a-z])trial', caseSensitive: false).hasMatch(
      textValue(
        item['link'] ??
            asMap(item['router_model'])['router'] ??
            item['share_link'],
      ),
    );

Map<String, dynamic> _bannerItem(Map<String, dynamic> raw) {
  if (raw['routerModel'] is Map) return raw;
  var link =
      [raw['link'], asMap(raw['router_model'])['router']]
          .map((value) => textValue(value))
          .where((value) => value.isNotEmpty)
          .firstOrNull ??
      '';
  final nested = RegExp(r'link=(.+)').firstMatch(link);
  if (nested != null) {
    final parts = nested.group(1)!.split('&');
    link = parts.length > 1
        ? '${parts.first}?${parts.skip(1).join('&')}'
        : parts.first;
  }
  final configured = textValue(raw['router']);
  final router = configured.isNotEmpty
      ? configured
      : link.isNotEmpty
      ? '/web'
      : '';
  return {
    ...raw,
    'router': router,
    'link': link,
    'routerModel': {
      'router': router,
      'link': link,
      'params': <String, dynamic>{},
    },
  };
}

class _ConfiguredBanner extends StatelessWidget {
  const _ConfiguredBanner({
    required this.data,
    required this.card,
    required this.style,
  });
  final Map<String, dynamic> data, card;
  final String style;
  @override
  Widget build(BuildContext context) {
    final items = asMaps(data['items']);
    if (!style.startsWith('banner')) {
      return _ImageBanner(data: data, card: card, style: style);
    }
    if (!items.any(_trialBannerItem)) {
      return _ImageBanner(
        data: {...data, 'items': items.map(_bannerItem).toList()},
        card: card,
        style: style,
      );
    }
    return ConfiguredReadCard(
      key: ValueKey(jsonEncode(items)),
      allowGuest: true,
      keepContentOnError: true,
      loading: const SizedBox.shrink(),
      refreshOnReturn: true,
      read: (context) async => asMap(
        await AppScope.of(
          context,
        ).api.get('/violet/api/trial_activity/progress'),
      ),
      builder: (context, value) => _ImageBanner(
        data: {
          ...data,
          'items':
              (value['is_settled'] == true
                      ? items.where((item) => !_trialBannerItem(item))
                      : items)
                  .map(_bannerItem)
                  .toList(),
        },
        card: card,
        style: style,
      ),
    );
  }
}

class _ImageBanner extends StatefulWidget {
  const _ImageBanner({
    required this.data,
    required this.card,
    required this.style,
  });
  final Map<String, dynamic> data, card;
  final String style;
  @override
  State<_ImageBanner> createState() => _ImageBannerState();
}

class _ImageBannerState extends State<_ImageBanner>
    with SingleTickerProviderStateMixin {
  int index = 0;
  final pages = PageController();
  late final AnimationController autoplay;
  bool reducedMotion = false;

  bool get canAutoplay =>
      !reducedMotion && asMaps(widget.data['items']).length > 1;

  void _restartAutoplay() {
    autoplay.reset();
    if (canAutoplay) autoplay.forward();
  }

  void _nextSlide(AnimationStatus status) {
    if (status != AnimationStatus.completed ||
        !mounted ||
        !canAutoplay ||
        !pages.hasClients) {
      return;
    }
    pages
        .animateToPage(
          (pages.page ?? 0).round() + 1,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        )
        .whenComplete(() {
          if (mounted) _restartAutoplay();
        });
  }

  @override
  void initState() {
    super.initState();
    autoplay = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addStatusListener(_nextSlide);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reducedMotion = MediaQuery.disableAnimationsOf(context);
    _restartAutoplay();
  }

  @override
  void didUpdateWidget(covariant _ImageBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (asMaps(oldWidget.data['items']).length !=
        asMaps(widget.data['items']).length) {
      final length = asMaps(widget.data['items']).length;
      if (index >= length) index = 0;
      if (pages.hasClients) pages.jumpToPage(index);
      _restartAutoplay();
    }
  }

  @override
  void dispose() {
    autoplay.dispose();
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textImage = widget.style.startsWith('textimgbanner');
    final items = asMaps(widget.data['items']).map((raw) {
      if (!textImage) return raw;
      String first(List<dynamic> values) =>
          values
              .map((value) => textValue(value))
              .where((value) => value.isNotEmpty)
              .firstOrNull ??
          '';
      final picture = first([
        raw['picture'],
        raw['image'],
        raw['icon'],
        widget.data['icon'],
        widget.data['picture'],
      ]);
      return <String, dynamic>{
        ...raw,
        'title': _localizedConfiguredText(
          context,
          raw,
          ['title_i18n'],
          ['title'],
        ),
        'subtitle': _localizedConfiguredText(
          context,
          raw,
          ['subtitle_i18n', 'sub_title_i18n', 'desc_i18n'],
          ['subtitle', 'sub_title', 'desc'],
        ),
        'picture': picture,
        'picture_dark': first([
          raw['picture_dark'],
          raw['image_dark'],
          raw['icon_dark'],
          widget.data['icon_dark'],
          widget.data['picture_dark'],
          widget.data['icon'],
          widget.data['picture'],
          picture,
        ]),
      };
    }).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final content = Stack(
      children: [
        PageView.builder(
          controller: pages,
          itemCount: items.length <= 1 ? items.length : null,
          onPageChanged: (value) {
            setState(() => index = value % items.length);
            _restartAutoplay();
          },
          itemBuilder: (context, page) {
            final i = page % items.length;
            final item = items[i];
            if (textImage) {
              return InkWell(
                onTap: () => openConfiguredItem(context, item),
                child: Stack(
                  children: [
                    PositionedDirectional(
                      start: 14,
                      top: 10,
                      width: 68,
                      height: 68,
                      child: Center(
                        child: S86Image(
                          _themedImage(context, item, 'picture'),
                          width: 68,
                          height: 53,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      start: 98,
                      end: 62,
                      top: 23,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: 16,
                            child: Text(
                              textValue(item['subtitle'] ?? item['sub_title']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                height: 15 / 11,
                                color: configuredColor(
                                  context,
                                  'var(--color-text-2)',
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 22,
                            child: Text(
                              textValue(item['title']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                height: 22 / 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }
            final info = asMap(item['picture_info']);
            final textBlock = asMap(
              info['picture_text_block'] ??
                  info['text_block'] ??
                  item['picture_text_block'],
            );
            final hasOverlay =
                _pictureBlocks(
                  info['picture_text_block'],
                ).any((block) => textValue(block['text']).isNotEmpty) ||
                _pictureBlocks(info['picture_cta_block']).isNotEmpty;
            return InkWell(
              onTap: () => openConfiguredItem(context, item),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  S86Image(
                    _themedImage(context, item, 'picture').isNotEmpty
                        ? _themedImage(context, item, 'picture')
                        : _themedImage(context, item, 'icon'),
                    fit: BoxFit.cover,
                  ),
                  if (!hasOverlay && textBlock.isNotEmpty)
                    _PictureCaption(item: item, block: textBlock),
                  if (hasOverlay) _PictureOverlay(info: info),
                ],
              ),
            );
          },
        ),
        if (textImage)
          PositionedDirectional(
            top: 10,
            end: 10,
            child: IgnorePointer(
              child: Container(
                width: 30,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.black
                      : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${index + 1}/${items.length}',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    height: 1.4,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xff747b87)
                        : const Color(0xff8b929d),
                  ),
                ),
              ),
            ),
          ),
        if (!textImage && items.length > 1)
          Positioned(
            bottom: 8,
            left: 20,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++)
                  InkWell(
                    onTap: () {
                      final current = (pages.page ?? 0).round();
                      final target =
                          current + (i - index + items.length) % items.length;
                      pages.animateToPage(
                        target,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut,
                      );
                    },
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: index == i ? 16 : 8,
                      height: 4,
                      decoration: BoxDecoration(
                        color: index == i
                            ? Theme.of(context).colorScheme.primary
                            : Colors.white.withValues(alpha: .2),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
    return textImage
        ? ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: configuredColor(context, 'var(--color-bg-2)'),
              child: SizedBox(height: 88, child: content),
            ),
          )
        : AspectRatio(
            aspectRatio: _aspectRatio(widget.card['aspect_ratio'], 2.36),
            child: content,
          );
  }
}

List<Map<String, dynamic>> _pictureBlocks(dynamic value) => value is List
    ? asMaps(value)
    : value is Map
    ? [asMap(value)]
    : [];

class _PictureCaption extends StatelessWidget {
  const _PictureCaption({required this.item, required this.block});
  final Map<String, dynamic> item, block;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .65,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              textValue(block['title'] ?? item['title']),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 20,
                color: configuredColor(context, block['title_color']),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              textValue(block['sub_title'] ?? item['sub_title']),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PictureOverlay extends StatelessWidget {
  const _PictureOverlay({required this.info});
  final Map<String, dynamic> info;

  double _percent(dynamic value) {
    final number = double.tryParse(textValue(value).replaceAll('%', ''));
    return number != null && number.isFinite ? number / 100 : 0;
  }

  FontWeight _weight(dynamic value) => switch (textValue(value).toLowerCase()) {
    'thin' || '100' => FontWeight.w100,
    'extralight' || '200' => FontWeight.w200,
    'light' || '300' => FontWeight.w300,
    'medium' || '500' => FontWeight.w500,
    'semibold' || '600' => FontWeight.w600,
    'bold' || '700' => FontWeight.w700,
    'extrabold' || '800' => FontWeight.w800,
    'black' || '900' => FontWeight.w900,
    _ => FontWeight.w400,
  };

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: LayoutBuilder(
      builder: (context, bounds) {
        Widget place(Map<String, dynamic> block, Widget child) => Positioned(
          top: bounds.maxHeight * _percent(block['top']),
          left: bounds.maxWidth * _percent(block['left']),
          width: (bounds.maxWidth * _percent(block['width'])).clamp(
            0,
            double.infinity,
          ),
          height: (bounds.maxHeight * _percent(block['height'])).clamp(
            0,
            double.infinity,
          ),
          child: child,
        );
        final dark = Theme.of(context).brightness == Brightness.dark;
        String nonempty(List<dynamic> values) =>
            values
                .map((value) => textValue(value))
                .where((value) => value.isNotEmpty)
                .firstOrNull ??
            '';
        Color color(Map<String, dynamic> block, String key, Color fallback) =>
            configuredRawColor(
              context,
              block[dark ? '${key}_dark' : key],
              fallback,
            );
        double font(dynamic value) {
          final size = _number(value, 14);
          return size == 0 ? 14 : size.clamp(1, 200);
        }

        return Stack(
          children: [
            for (final block in _pictureBlocks(info['picture_text_block']))
              if (textValue(block['text']).isNotEmpty)
                place(
                  block,
                  IgnorePointer(
                    child: ClipRect(
                      child: RichText(
                        text: TextSpan(
                          text: textValue(block['text']),
                          style: TextStyle(
                            fontFamily: Theme.of(
                              context,
                            ).textTheme.bodyMedium?.fontFamily,
                            fontSize: font(block['font_size']),
                            fontWeight: _weight(block['font_weight']),
                            color: color(
                              block,
                              'color',
                              dark ? Colors.black : Colors.white,
                            ),
                          ),
                          children: [
                            if (textValue(block['accent_text']).isNotEmpty)
                              TextSpan(
                                text: textValue(block['accent_text']),
                                style: TextStyle(
                                  color: color(
                                    block,
                                    'accent_color',
                                    dark ? Colors.black : Colors.white,
                                  ),
                                  fontWeight: _weight(
                                    block['accent_font_weight'],
                                  ),
                                  fontSize: font(block['accent_font_size']),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            for (final block in _pictureBlocks(info['picture_cta_block']))
              if (nonempty([block['title'], block['text']]).isNotEmpty)
                place(
                  block,
                  Material(
                    color: color(block, 'bg_color', Colors.transparent),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        _number(block['corner'], 0).clamp(0, 1000),
                      ),
                      side: BorderSide(
                        color: color(block, 'border_color', Colors.transparent),
                        width: _number(block['border_width'], 0).clamp(0, 100),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => openConfiguredItem(context, block),
                      child: Center(
                        child: Text(
                          nonempty([block['title'], block['text']]),
                          overflow: TextOverflow.clip,
                          style: TextStyle(
                            color: color(
                              block,
                              'title_color',
                              color(
                                block,
                                'color',
                                dark ? Colors.white : Colors.black,
                              ),
                            ),
                            fontSize: font(
                              _number(block['title_font_size'], 0) == 0
                                  ? block['font_size']
                                  : block['title_font_size'],
                            ),
                            fontWeight: _weight(
                              nonempty([
                                block['title_font_weight'],
                                block['font_weight'],
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    ),
  );
}

class _SlipCard extends StatelessWidget {
  const _SlipCard({required this.data, required this.card});
  final Map<String, dynamic> data, card;
  @override
  Widget build(BuildContext context) {
    final items = asMaps(data['items']);
    if (items.isEmpty) return const SizedBox.shrink();
    final ratio = _aspectRatio(card['aspect_ratio'], 0);
    final dark = Theme.of(context).brightness == Brightness.dark;

    Widget slide(Map<String, dynamic> item) {
      final picture = textValue(item['picture']);
      final light = picture.isNotEmpty ? picture : textValue(item['icon']);
      final source = dark
          ? textValue(item['picture_dark'] ?? item['icon_dark'] ?? light)
          : light;
      final info = asMap(item['picture_info'] ?? item);
      final hasOverlay =
          _pictureBlocks(
            info['picture_text_block'],
          ).any((block) => textValue(block['text']).isNotEmpty) ||
          _pictureBlocks(info['picture_cta_block']).any(
            (block) =>
                textValue(block['title']).isNotEmpty ||
                textValue(block['text']).isNotEmpty,
          );
      final legacyCaption = asMap(
        info['picture_text_block'] ??
            info['text_block'] ??
            item['picture_text_block'],
      );
      final itemRatio = ratio > 0
          ? ratio
          : source.isEmpty && !hasOverlay && legacyCaption.isNotEmpty
          ? 2.36
          : 0.0;
      final content = Stack(
        fit: itemRatio > 0 ? StackFit.expand : StackFit.loose,
        children: [
          InkWell(
            onTap: () => openConfiguredItem(context, item),
            child: S86Image(source, width: double.infinity, fit: BoxFit.fill),
          ),
          if (hasOverlay)
            _PictureOverlay(info: info)
          else if (legacyCaption.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: _PictureCaption(item: item, block: legacyCaption),
              ),
            ),
        ],
      );
      return itemRatio > 0
          ? AspectRatio(aspectRatio: itemRatio, child: content)
          : content;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = items.length == 1
            ? constraints.maxWidth
            : items.length == 2
            ? (constraints.maxWidth - 12) / 2
            : (constraints.maxWidth - 24) / 2.5;
        final stretch = ratio <= 0 && items.length > 1;
        final row = Row(
          crossAxisAlignment: stretch
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              SizedBox(
                width: width,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: slide(items[i]),
                ),
              ),
            ],
          ],
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: stretch ? IntrinsicHeight(child: row) : row,
        );
      },
    );
  }
}

String _localizedConfiguredText(
  BuildContext context,
  Map<String, dynamic> item,
  List<String> keys,
  List<String> fallback,
) {
  final locale = AppScope.of(
    context,
  ).locale.trim().toLowerCase().replaceAll('_', '-');
  final languages = {
    locale,
    if (locale == 'zh-cn') 'zh-hans',
    if (locale == 'zh-tw') 'zh-hant',
  };
  for (final key in keys) {
    final found = asMaps(item[key])
        .where(
          (row) => languages.contains(
            textValue(row['lang']).trim().toLowerCase().replaceAll('_', '-'),
          ),
        )
        .firstOrNull;
    if (found != null && textValue(found['value']).isNotEmpty) {
      return textValue(found['value']);
    }
  }
  for (final key in fallback) {
    if (item[key] != null) return textValue(item[key]);
  }
  return '';
}

class _ActivityEntryCard extends StatelessWidget {
  const _ActivityEntryCard({required this.data, required this.aspectRatio});
  final Map<String, dynamic> data;
  final double aspectRatio;
  @override
  Widget build(BuildContext context) {
    final items = asMaps(data['items']).take(3).toList();
    if (items.length != 3) return const SizedBox.shrink();
    final small = MediaQuery.sizeOf(context).width <= 340;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget entry(int index) {
      final item = items[index];
      final model = asMap(item['routerModel'] ?? item['router_model']);
      final enabled =
          textValue(model['router'] ?? item['router']).isNotEmpty ||
          textValue(model['link'] ?? item['link']).isNotEmpty;
      final picture =
          [
                if (dark) ...[
                  item['pictureDark'],
                  item['picture_dark'],
                  item['image_dark'],
                  item['icon_dark'],
                ],
                item['picture'],
                item['image'],
                item['icon'],
              ]
              .map((value) => textValue(value))
              .where((value) => value.isNotEmpty)
              .firstOrNull ??
          '';
      final (imageTop, imageLeft, imageRight, imageSize) = switch (index) {
        0 => (small ? 45.0 : 44.0, 18.0, null, small ? 96.0 : 106.761),
        1 => (small ? -6.0 : -9.0, null, -3.0, small ? 74.0 : 83.0),
        _ => (small ? -7.0 : -10.0, null, -2.0, small ? 78.0 : 87.0),
      };
      return Material(
        color: configuredColor(context, 'var(--color-bg-2)'),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: Theme.of(context).dividerColor, width: .5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('activity-entry-$index'),
          onTap: enabled ? () => openConfiguredItem(context, item) : null,
          child: Stack(
            children: [
              if (picture.isNotEmpty)
                Positioned(
                  top: imageTop,
                  left: imageLeft,
                  right: imageRight,
                  child: Transform.rotate(
                    angle: index == 2 ? math.pi / 30 : 0,
                    child: S86Image(
                      picture,
                      width: imageSize,
                      height: imageSize,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              Positioned(
                top: index == 0 ? 18 : 17,
                left: 14,
                right: index == 0
                    ? null
                    : small
                    ? 70
                    : 82,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: index == 0 ? 66 : double.infinity,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _localizedConfiguredText(
                          context,
                          item,
                          ['title_i18n'],
                          ['title'],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          height: 16 / 14,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              _localizedConfiguredText(
                                context,
                                item,
                                [
                                  'subtitle_i18n',
                                  'sub_title_i18n',
                                  'desc_i18n',
                                ],
                                ['subtitle', 'sub_title', 'desc'],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 14 / 12,
                                color: configuredColor(
                                  context,
                                  'var(--color-text-2)',
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 3),
                          const Icon(
                            Icons.arrow_circle_right_outlined,
                            size: 10,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final horizontalPadding = small ? 12.0 : 16.0;
    final gap = small ? 8.0 : 12.0;
    return LayoutBuilder(
      builder: (_, bounds) => Container(
        constraints: BoxConstraints(
          minHeight: aspectRatio > 0 ? bounds.maxWidth / aspectRatio : 0,
        ),
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          small ? 15 : 19,
          horizontalPadding,
          small ? 14 : 16,
        ),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: SizedBox(
            height: small ? 136 : 140,
            child: Row(
              children: [
                SizedBox(
                  width: (bounds.maxWidth - 2 * horizontalPadding - gap) * .396,
                  child: entry(0),
                ),
                SizedBox(width: gap),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: entry(1)),
                      const SizedBox(height: 8),
                      Expanded(child: entry(2)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GridCard extends StatefulWidget {
  const _GridCard({required this.data, required this.style, this.titleColor});
  final Map<String, dynamic> data;
  final String style;
  final dynamic titleColor;
  @override
  State<_GridCard> createState() => _GridCardState();
}

class _GridCardState extends State<_GridCard> {
  double progress = 0;
  @override
  Widget build(BuildContext context) {
    final items = asMaps(widget.data['items']);
    if (items.isEmpty) return const SizedBox.shrink();
    final homeInbox = HomeInboxEntries.contains(context);
    final raw = num.tryParse(
      textValue(widget.data['num_per_line'] ?? widget.data['numPerLine']),
    );
    final requested =
        raw != null && raw.isFinite && raw > 0 && raw == raw.truncateToDouble()
        ? raw.toInt()
        : 5;
    final horizontal = widget.style == 'grid_2',
        compact = widget.style == 'grid_1';
    final columns = horizontal
        ? requested
        : items.length < requested
        ? items.length
        : requested;
    final gap = horizontal ? 0.0 : 16.0;
    final icon = horizontal
        ? 28.0
        : compact
        ? 36.0
        : 48.0;
    final font = horizontal
        ? 12.0
        : compact
        ? 13.0
        : 14.0;
    Widget itemIcon(Map<String, dynamic> item) {
      final image = S86Image(
        _themedImage(context, item, 'icon'),
        width: icon,
        height: icon,
        fit: horizontal ? BoxFit.fill : BoxFit.contain,
      );
      return homeInbox && isConfiguredInbox(context, item)
          ? InboxUnreadDot(child: image)
          : image;
    }

    return Padding(
      padding: horizontal
          ? const EdgeInsets.fromLTRB(15, 12, 15, 12)
          : compact
          ? const EdgeInsets.fromLTRB(15, 14, 15, 12)
          : EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final cell = ((bounds.maxWidth - gap * (columns - 1)) / columns)
              .clamp(0.0, bounds.maxWidth);
          final entries = <Widget>[
            for (final item in items)
              SizedBox(
                width: cell,
                child: InkWell(
                  onTap: () => openConfiguredItem(context, item),
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: horizontal || compact ? 0 : 5,
                    ),
                    child: Column(
                      children: [
                        itemIcon(item),
                        SizedBox(
                          height: horizontal
                              ? 10
                              : compact
                              ? 8
                              : 4,
                        ),
                        Text(
                          textValue(item['title']),
                          textAlign: TextAlign.center,
                          maxLines: horizontal ? 1 : null,
                          overflow: horizontal ? TextOverflow.ellipsis : null,
                          style: TextStyle(
                            fontSize: font,
                            height: horizontal ? 1.5 : 1,
                            letterSpacing: 0,
                            fontWeight: FontWeight.w400,
                            color: configuredColor(context, widget.titleColor),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ];
          if (!horizontal) {
            return Wrap(
              spacing: gap,
              runSpacing: compact ? 20 : 8,
              children: entries,
            );
          }
          return Column(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (notice) {
                  final extent = notice.metrics.maxScrollExtent;
                  final next = extent <= 0
                      ? 0.0
                      : (notice.metrics.pixels / extent).clamp(0.0, 1.0);
                  if (next != progress) setState(() => progress = next);
                  return false;
                },
                child: SingleChildScrollView(
                  key: const ValueKey('configured-grid-horizontal'),
                  scrollDirection: Axis.horizontal,
                  child: Row(children: entries),
                ),
              ),
              if (items.length > columns)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    key: const ValueKey('configured-grid-progress'),
                    width: 25,
                    height: 3,
                    decoration: BoxDecoration(
                      color: configuredColor(context, 'var(--color-text-4)'),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    alignment: Alignment(-1 + 2 * progress, 0),
                    child: Container(
                      width: 13,
                      height: 3,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ConfiguredListCard extends StatelessWidget {
  const _ConfiguredListCard({required this.data, required this.grid});
  final Map<String, dynamic> data;
  final bool grid;
  @override
  Widget build(BuildContext context) {
    Widget content(Map<String, dynamic> status) {
      final app = AppScope.of(context);
      final items = asMaps(data['items']).map((raw) {
        final model = asMap(raw['routerModel'] ?? raw['router_model']);
        final identity = textValue(
          model['router'] ?? raw['router'],
        ).contains('auth');
        final number = int.tryParse(
          textValue(status['identity_status'] ?? app.user['identity_status']),
        );
        final label = identity
            ? switch (number) {
                0 => app.t('certification'),
                1 => app.t('under_review'),
                2 => app.t('certified'),
                3 => app.t('identity_submit_failed_title'),
                _ => '',
              }
            : textValue(
                asMap(raw['statusData'])['label'] ?? raw['status_label'],
              );
        final color = identity
            ? switch (number) {
                0 => '#2D7AFF',
                1 => '#FF7913',
                2 => 'var(--color-success)',
                3 => 'var(--color-danger)',
                _ => '',
              }
            : textValue(
                asMap(raw['statusData'])['color'] ?? raw['status_color'],
              );
        return <String, dynamic>{
          ...raw,
          if (identity) 'routerModel': {'router': '/mine/auth'},
          'statusData': {'label': app.loggedIn ? label : '', 'color': color},
        };
      }).toList();
      return grid
          ? _ListGridCard(data: {...data, 'items': items})
          : _ListCard(data: {...data, 'items': items});
    }

    if (!AppScope.of(context).loggedIn ||
        !asMaps(data['items']).any(
          (raw) => textValue(
            asMap(raw['routerModel'] ?? raw['router_model'])['router'] ??
                raw['router'],
          ).contains('auth'),
        )) {
      return content({});
    }
    return ConfiguredReadCard(
      keepContentOnError: true,
      read: (context) => readFundingVerification(AppScope.of(context)),
      builder: (context, status) => content(status),
    );
  }
}

String _configuredListIcon(BuildContext context, Map<String, dynamic> item) {
  final adapted = textValue(item['leftIcon']);
  if (adapted.isNotEmpty) return adapted;
  final left = _themedImage(context, item, 'left_icon');
  return left.isNotEmpty ? left : _themedImage(context, item, 'icon');
}

class _ListGridCard extends StatelessWidget {
  const _ListGridCard({required this.data});
  final Map<String, dynamic> data;
  @override
  Widget build(BuildContext context) {
    final items = asMaps(data['items']);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        spacing: 8,
        children: [
          for (var start = 0; start < items.length; start += 3)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  for (var column = 0; column < 3; column++)
                    Expanded(
                      child: start + column < items.length
                          ? _tile(context, items[start + column])
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> item) {
    final icon = _configuredListIcon(context, item);
    return Material(
      color: configuredColor(context, 'var(--color-bg-2)'),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => openConfiguredItem(context, item),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              if (icon.isNotEmpty) S86Image(icon, width: 28, height: 28),
              Text(
                textValue(item['title']),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  height: 1.5,
                  letterSpacing: 0,
                  color: configuredColor(context, 'var(--color-text)'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({required this.data});
  final Map<String, dynamic> data;
  @override
  Widget build(BuildContext context) {
    final items = asMaps(data['items']);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          for (final (index, item) in items.indexed) ...[
            if (index > 0) const Divider(height: .5, thickness: .5),
            _row(context, item),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> item) {
    final icon = _configuredListIcon(context, item);
    final tip = textValue(item['rightTip'] ?? item['right_tip']);
    final status = asMap(item['statusData']);
    final label = textValue(status['label']);
    final rightIcon = textValue(item['rightIcon']);
    return InkWell(
      onTap: () => openConfiguredItem(context, item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            if (icon.isNotEmpty) ...[
              ClipOval(
                child: S86Image(icon, width: 24, height: 24, fit: BoxFit.fill),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  textValue(item['title']),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    height: 1.5,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ),
            if (tip.isNotEmpty)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 6, 0),
                  child: Text(
                    tip,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      letterSpacing: 0,
                      color: configuredColor(context, 'var(--color-text-2)'),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(width: 6),
            if (label.isNotEmpty)
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1.5,
                    letterSpacing: 0,
                    color: configuredRawColor(
                      context,
                      status['color'],
                      Colors.white,
                    ),
                  ),
                ),
              ),
            if (rightIcon.isNotEmpty)
              S86Image(rightIcon, width: 24, height: 24)
            else
              Icon(
                Icons.chevron_right,
                color: configuredColor(context, 'var(--color-text-3)'),
                size: 14,
              ),
          ],
        ),
      ),
    );
  }
}

class _HeadlineCard extends StatefulWidget {
  const _HeadlineCard({required this.data, required this.style});
  final Map<String, dynamic> data;
  final String style;
  @override
  State<_HeadlineCard> createState() => _HeadlineCardState();
}

class _HeadlineCardState extends State<_HeadlineCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController animation = AnimationController(vsync: this);
  @override
  void initState() {
    super.initState();
    _configure();
  }

  void _configure() {
    animation.duration = Duration(
      seconds: widget.style == 'horse_2'
          ? 15
          : 3 * asMaps(widget.data['items']).length.clamp(1, 10000),
    );
    animation.repeat();
  }

  @override
  void didUpdateWidget(covariant _HeadlineCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.style != widget.style ||
        asMaps(oldWidget.data['items']).length !=
            asMaps(widget.data['items']).length) {
      animation.reset();
      _configure();
    }
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  Widget _button(BuildContext context, String key, String fallback) {
    final button = asMap(widget.data[key]);
    final image = _themedImage(context, button, 'icon');
    final dark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: button.isEmpty ? null : () => openConfiguredItem(context, button),
      child: S86Image(
        image.isNotEmpty
            ? image
            : 'assets/images/components/${fallback}_icon${dark ? '_dark' : ''}.png',
        width: 24,
        height: 24,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = asMaps(widget.data['items']);
    if (items.isEmpty) return const SizedBox.shrink();
    final horizontal = widget.style == 'horse_2';
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontal ? 8 : 15),
      child: Row(
        children: [
          _button(context, 'left_button', 'left'),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: widget.style == 'horse_3' ? 52 : 40,
              child: AnimatedBuilder(
                animation: animation,
                builder: (context, _) {
                  if (horizontal) {
                    const textStyle = TextStyle(fontSize: 14);
                    final widths = items.map((item) {
                      final painter = TextPainter(
                        text: TextSpan(
                          text: textValue(item['title']),
                          style: textStyle,
                        ),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                      )..layout();
                      final width = painter.width + 40;
                      painter.dispose();
                      return width;
                    }).toList();
                    final width = widths.fold<double>(0, (a, b) => a + b);
                    return ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth: 0,
                        maxWidth: double.infinity,
                        child: Transform.translate(
                          offset: Offset(-animation.value * width, 0),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var copy = 0; copy < 2; copy++)
                                for (var i = 0; i < items.length; i++)
                                  SizedBox(
                                    width: widths[i],
                                    child: InkWell(
                                      onTap: () =>
                                          openConfiguredItem(context, items[i]),
                                      child: Text(
                                        textValue(items[i]['title']),
                                        maxLines: 1,
                                        style: textStyle,
                                      ),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }
                  final selected = (animation.value * items.length)
                      .floor()
                      .clamp(0, items.length - 1);
                  final item = items[selected];
                  return InkWell(
                    onTap: () => openConfiguredItem(context, item),
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        transitionBuilder: (child, value) => SlideTransition(
                          position: Tween(
                            begin: const Offset(0, 1),
                            end: Offset.zero,
                          ).animate(value),
                          child: FadeTransition(opacity: value, child: child),
                        ),
                        child: Align(
                          key: ValueKey(selected),
                          alignment: Alignment.centerLeft,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                textValue(item['title']),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                              if (widget.style == 'horse_3' &&
                                  textValue(item['sub_title']).isNotEmpty)
                                Text(
                                  textValue(item['sub_title']),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(width: 8),
          _button(context, 'right_button', 'right'),
        ],
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.style, this.level, this.verification});
  final String style;
  final Map<String, dynamic>? level, verification;
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final modern = style == 'header_6';
    if ((modern || style == 'header_5') && level == null) {
      return ConfiguredReadCard(
        keepContentOnError: true,
        read: (context) async {
          final app = AppScope.of(context);
          Future<Map<String, dynamic>> read(Future<dynamic> request) async {
            try {
              return asMap(await request);
            } catch (_) {
              return {};
            }
          }

          final results = await Future.wait([
            read(readVipLevel(app)),
            if (modern) read(readFundingVerification(app)),
          ]);
          return {
            'level': results.first,
            'verification': modern ? results.last : <String, dynamic>{},
          };
        },
        builder: (context, value) => _ProfileHeader(
          style: style,
          level: asMap(value['level']),
          verification: asMap(value['verification']),
        ),
      );
    }
    final nickname = textValue(state.user['nickname']);
    final name = nickname.isNotEmpty
        ? nickname
        : textValue(state.user['name'], '--');
    final avatar = textValue(state.user['avatar']);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final currentLevel = asMap((level ?? {})['current_level']);
    final rawLevel =
        [currentLevel['vip_level'], currentLevel['name']]
            .map((value) => textValue(value))
            .where((value) => value.isNotEmpty)
            .firstOrNull ??
        (modern ? 'VIP 1' : 'VIP1');
    if (!modern) {
      final white = style == 'header_5';
      final foreground = white
          ? Colors.white
          : Theme.of(context).colorScheme.onSurface;
      final uid = textValue(state.user['id']);
      void openMain() =>
          openLink(context, state.loggedIn ? '/mine/info' : '/mine/login');
      Widget action(String asset, String route, {double size = 24}) => InkWell(
        key: ValueKey('$style-$asset'),
        onTap: () => openLink(context, route),
        child: CustomerServiceUnreadDot(
          enabled: asset == 'service',
          child: S86Image(
            'assets/images/profile/$asset${dark ? '_dark' : ''}.svg',
            width: size,
            height: size,
            color: white ? Colors.white : null,
          ),
        ),
      );
      Widget image(double size) => ClipOval(
        key: ValueKey('$style-avatar'),
        child: S86Image(
          avatar.isNotEmpty ? avatar : 'assets/images/profile/avatar.svg',
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
      Widget copy() => InkWell(
        key: ValueKey('$style-copy-uid'),
        onTap: uid.isEmpty
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: uid));
                if (context.mounted) {
                  showMessage(context, state.t('copy_success'));
                }
              },
        child: S86Image(
          'assets/images/profile/copy${dark ? '_dark' : ''}.svg',
          width: 14,
          height: 14,
          color: white ? Colors.white : null,
        ),
      );
      Widget identity({bool center = false, bool editable = false}) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: center
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  state.loggedIn ? name : state.t('Header.please_login'),
                  key: ValueKey('$style-name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: style == 'header_4' && !state.loggedIn ? 18 : 16,
                    fontWeight: style == 'header_2' || white
                        ? FontWeight.w500
                        : FontWeight.w700,
                  ),
                ),
              ),
              if (editable && state.loggedIn) ...[
                const SizedBox(width: 4),
                action('edit', '/mine/info', size: 20),
              ],
            ],
          ),
          SizedBox(height: style == 'header_4' ? 8 : 3),
          if (state.loggedIn)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    '${style == 'header_4'
                        ? 'ID: '
                        : (style == 'header_' || style == 'header_1')
                        ? 'uid:'
                        : 'UID: '}$uid',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: white
                          ? Colors.white
                          : configuredColor(context, 'var(--color-text-2)'),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                copy(),
              ],
            )
          else
            Text(
              state.t('Header.profile_login_tip'),
              maxLines: 2,
              style: TextStyle(
                fontSize: 12,
                color: white
                    ? Colors.white.withValues(alpha: .8)
                    : const Color(0xff8b929d),
              ),
            ),
        ],
      );
      Widget tools() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          action('service', '/mine/service'),
          SizedBox(width: style == 'header_4' ? 16 : 8),
          action('setup', '/mine/setting'),
        ],
      );
      if (white) {
        return SizedBox(
          height: 76,
          child: Stack(
            children: [
              Positioned(
                top: 10,
                right: 24,
                child: action('setup', '/mine/setting'),
              ),
              Positioned(
                top: 20,
                left: 17,
                right: 52,
                child: InkWell(
                  onTap: openMain,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        height: 56,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            image(48),
                            if (state.loggedIn)
                              Positioned(
                                top: 42,
                                left: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: const Color(0xfff7d99b),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Text(
                                    rawLevel,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Color(0xff6b3a00),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: identity()),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      }
      if (style == 'header_2') {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Align(alignment: Alignment.centerRight, child: tools()),
              ),
              const SizedBox(height: 14),
              InkWell(
                onTap: openMain,
                child: Column(
                  children: [
                    SizedBox(
                      width: 50,
                      height: 50,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(left: 0, child: image(50)),
                          Positioned(
                            right: -10,
                            bottom: 0,
                            child: action('edit', '/mine/info', size: 20),
                          ),
                        ],
                      ),
                    ),
                    identity(center: true),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      if (style == 'header_3') {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            children: [
              Align(alignment: Alignment.centerRight, child: tools()),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: openMain,
                      child: identity(editable: true),
                    ),
                  ),
                  const SizedBox(width: 12),
                  image(50),
                ],
              ),
            ],
          ),
        );
      }
      if (style == 'header_4') {
        return ColoredBox(
          color: configuredColor(context, 'var(--color-bg-card)'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Column(
              children: [
                Align(alignment: Alignment.centerRight, child: tools()),
                const SizedBox(height: 12),
                InkWell(
                  onTap: openMain,
                  child: Row(
                    children: [
                      image(56),
                      const SizedBox(width: 12),
                      Expanded(child: identity()),
                      const Icon(
                        Icons.chevron_right,
                        size: 20,
                        color: Color(0xff8b929d),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: openMain,
              child: Row(
                children: [
                  image(50),
                  const SizedBox(width: 8),
                  Expanded(child: identity(editable: true)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          tools(),
        ],
      );
    }
    final status = int.tryParse(
      textValue((verification ?? {})['identity_status']),
    );
    final uncertified = state.t('Header_6.uncertified');
    final verificationLabel = switch (status) {
      0 when uncertified != 'Header_6.uncertified' => uncertified,
      1 => state.t('under_review'),
      2 => state.t('certified'),
      3 => state.t('identity_submit_failed_title'),
      _ => state.t('certification'),
    };
    final vip = rawLevel.replaceFirst(
      RegExp(r'^VIP\s*', caseSensitive: false),
      'VIP ',
    );
    final secondary = configuredColor(context, 'var(--color-text-2)');
    Widget tag(
      String label,
      Color background,
      Color foreground, {
      bool vip = false,
    }) => Container(
      constraints: BoxConstraints(
        minWidth: vip ? 35.5769 : 33.6538,
        maxWidth: 88.4615,
        minHeight: 13.4615,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2.8846),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(1.9231),
      ),
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: foreground,
            fontSize: 10,
            height: 11.5385 / 10,
            fontWeight: vip ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
    return ColoredBox(
      color: configuredColor(context, 'var(--color-bg-card-2)'),
      child: Column(
        children: [
          SizedBox(
            height: 39.4231,
            child: Padding(
              padding: const EdgeInsets.only(right: 5.7692),
              child: Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 42.3077,
                    height: 39.4231,
                  ),
                  padding: EdgeInsets.zero,
                  tooltip: state.t('contact_customer_service'),
                  onPressed: () => openLink(context, '/mine/service'),
                  icon: CustomerServiceUnreadDot(
                    child: S86Image(
                      'assets/images/profile/service${dark ? '_dark' : ''}.svg',
                      width: 23.0769,
                      height: 23.0769,
                    ),
                  ),
                ),
              ),
            ),
          ),
          InkWell(
            onTap: () => openLink(
              context,
              state.loggedIn ? '/mine/info' : '/mine/login',
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 15.3846,
                vertical: 11.5385,
              ),
              child: Row(
                children: [
                  ClipOval(
                    child: ColoredBox(
                      color: dark
                          ? const Color(0xff2d7aff).withValues(alpha: .18)
                          : const Color(0xffe8f0ff),
                      child: S86Image(
                        avatar.isNotEmpty
                            ? avatar
                            : 'assets/images/profile/avatar.svg',
                        width: 57.6923,
                        height: 57.6923,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 11.5385),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 173.0769),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              state.loggedIn
                                  ? (name.isEmpty ? '--' : name)
                                  : state.t('Header.please_login'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 13.4615 / 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3.8462),
                            Text(
                              state.loggedIn
                                  ? 'UID:${textValue(state.user['id'])}'
                                  : state.t('Header.profile_login_tip'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: secondary,
                                fontSize: 12,
                                height: 13.4615 / 12,
                              ),
                            ),
                            if (state.loggedIn) ...[
                              const SizedBox(height: 5.7692),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 3.8462,
                                children: [
                                  Flexible(
                                    child: tag(
                                      verificationLabel,
                                      status == 2
                                          ? configuredColor(
                                              context,
                                              'var(--color-success-soft)',
                                            )
                                          : configuredColor(
                                              context,
                                              'var(--color-bg-2)',
                                            ),
                                      status == 2
                                          ? (dark
                                                ? configuredColor(
                                                    context,
                                                    'var(--color-success)',
                                                  )
                                                : const Color(0xff007a39))
                                          : secondary,
                                    ),
                                  ),
                                  Flexible(
                                    child: tag(
                                      vip,
                                      dark
                                          ? const Color(
                                              0xffffb907,
                                            ).withValues(alpha: .12)
                                          : const Color(0xfffff7eb),
                                      dark
                                          ? const Color(0xffffb907)
                                          : const Color(0xff7a5200),
                                      vip: true,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 19.2308,
                    color: configuredColor(
                      context,
                      'var(--color-text-3)',
                    ).withValues(alpha: .5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BalanceCard extends StatefulWidget {
  const _BalanceCard({required this.style, required this.data});
  final String style;
  final Map<String, dynamic> data;
  @override
  State<_BalanceCard> createState() => _BalanceCardState();
}

class _BalanceCardState extends State<_BalanceCard> {
  bool visible = true;
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), style = widget.style;
    final extended = style == 'balance_5' || style == 'balance_6';
    final simulation = textValue(state.account['type']) == '1';
    final matchingAccount = asMaps(state.wallet['TransAccount'])
        .where(
          (row) =>
              textValue(row['id']) == textValue(state.account['id']) &&
              textValue(row['type']) == textValue(state.account['type']) &&
              textValue(row['platform']).toUpperCase() == state.platform,
        )
        .firstOrNull;
    final equity =
        state.account['equity'] ??
        (matchingAccount == null ? null : matchingAccount['equity']);
    final amount = configuredAmount(state.loggedIn ? equity : null);
    final primary = style == 'balance_3' || style == 'balance_4'
        ? (amount == '— —' ? amount : '\$$amount')
        : amount;
    final wallets = asMaps(state.wallet['Wallet']);
    final balances = wallets
        .map((wallet) => num.tryParse(textValue(wallet['balance'])))
        .toList();
    final walletAmount =
        !state.loggedIn ||
            wallets.isEmpty ||
            balances.any((value) => value == null || !value.isFinite)
        ? '— —'
        : configuredAmount(balances.fold<num>(0, (sum, value) => sum + value!));
    final white = style == 'balance_6';
    final secondary = const Color(0xff8b929d);
    final foreground = white
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    Widget number(String value, double size, FontWeight weight) => Text(
      visible ? value : '****',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: size,
        height: 1.25,
        fontWeight: weight,
        color: foreground,
      ),
    );
    final title = Text(
      state.t(
        extended
            ? (simulation
                  ? 'Balance_5.simulation_net_worth_title'
                  : 'Balance_5.real_net_worth_title')
            : 'Balance.total_assets_title',
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: extended ? 13 : 12, color: secondary),
    );
    final titleRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: title),
        if (style == 'balance_3' || style == 'balance_4' || extended) ...[
          const SizedBox(width: 4),
          InkWell(
            key: ValueKey('$style-toggle-amount'),
            onTap: () => setState(() => visible = !visible),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(
                visible
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: extended ? 15 : 16,
                color: secondary,
              ),
            ),
          ),
        ] else
          const Icon(Icons.chevron_right, size: 14, color: Color(0xff8b929d)),
      ],
    );
    Widget content;
    if (extended) {
      Widget stat(String label, String value) => SizedBox(
        width: 100,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              state.t(label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                height: 1.5,
                color: Color(0xff8b929d),
              ),
            ),
            number(value, 14, FontWeight.w500),
          ],
        ),
      );
      content = Container(
        key: ValueKey('$style-${simulation ? 'simulation' : 'real'}'),
        constraints: BoxConstraints(minHeight: simulation ? 104 : 158),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: white
              ? Colors.transparent
              : configuredColor(context, 'var(--color-bg-card-2)'),
          borderRadius: BorderRadius.circular(16),
          border: !white && Theme.of(context).brightness == Brightness.dark
              ? Border.all(color: Theme.of(context).dividerColor, width: .5)
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            titleRow,
            const SizedBox(height: 2),
            number(primary, 24, FontWeight.w500),
            Text(
              state.t('Balance_5.real_net_worth_desc'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                height: 2,
                color: Color(0xff8b929d),
              ),
            ),
            if (!simulation) ...[
              if (!white)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Divider(
                    height: .5,
                    thickness: .5,
                    color: Theme.of(context).dividerColor,
                  ),
                ),
              SizedBox(height: white ? 22 : 8),
              Wrap(
                spacing: 31,
                runSpacing: 8,
                children: [
                  stat(
                    'Balance_5.total_assets',
                    configuredAmount(
                      state.loggedIn ? state.wallet['total_amount_usd'] : null,
                    ),
                  ),
                  stat('Balance_5.wallet_available', walletAmount),
                ],
              ),
            ],
          ],
        ),
      );
    } else {
      final centered = !['balance_2', 'balance_3', 'balance_4'].contains(style);
      content = Padding(
        padding: style == 'balance_2'
            ? const EdgeInsets.fromLTRB(27, 10, 16, 10)
            : EdgeInsets.symmetric(
                horizontal: centered ? 0 : 16,
                vertical: style == 'balance_4'
                    ? 14
                    : style == 'balance_3'
                    ? 12
                    : 10,
              ),
        child: Column(
          crossAxisAlignment: centered
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            titleRow,
            SizedBox(
              height: style == 'balance_2'
                  ? 6
                  : style == 'balance_3'
                  ? 10
                  : style == 'balance_4'
                  ? 8
                  : 0,
            ),
            number(
              primary,
              style == 'balance_2' ? 30 : 28,
              centered ? FontWeight.w300 : FontWeight.w600,
            ),
          ],
        ),
      );
      content = InkWell(
        key: ValueKey('$style-open-assets'),
        onTap: () => openLink(context, '/mine/wallet'),
        child: content,
      );
    }
    return content;
  }
}

class _AccountList2 extends StatefulWidget {
  const _AccountList2({this.modern = true});
  final bool modern;
  @override
  State<_AccountList2> createState() => _AccountList2State();
}

class _AccountList2State extends State<_AccountList2> with RouteAware {
  bool busy = false;
  int _routeDeparture = 0;
  ({AppState state, int generation, Future<void> future})? _accountRead;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  PageRoute<dynamic>? _pageRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _routeDeparture++;
    final routes = AppScope.pageRoutesOf(context);
    final route = ModalRoute.of(context);
    final page = route is PageRoute<dynamic> ? route : null;
    if (routes == _pageRoutes && page == _pageRoute) return;
    _pageRoutes?.unsubscribe(this);
    _pageRoutes = routes;
    _pageRoute = page;
    if (page != null) routes?.subscribe(this, page);
  }

  @override
  void didPopNext() {
    // 两种账户卡回页只重新读取钱包，交易账户沿用已有会话数据。
    if (mounted) unawaited(AppScope.of(context).refreshWallet());
  }

  @override
  void dispose() {
    _pageRoutes?.unsubscribe(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final state = AppScope.of(context);
      if (!state.loggedIn) return;
      final generation = state.api.sessionGeneration;
      final departure = _routeDeparture;
      try {
        await _refreshAccounts(state);
      } catch (error) {
        if (mounted &&
            !busy &&
            identical(AppScope.of(context), state) &&
            state.loggedIn &&
            state.api.sessionGeneration == generation &&
            _routeDeparture == departure &&
            (ModalRoute.of(context)?.isCurrent ?? true)) {
          showMessage(context, '$error');
        }
      }
    });
  }

  Future<void> _refreshAccounts(AppState state) async {
    final generation = state.api.sessionGeneration;
    final running = _accountRead;
    if (running != null &&
        identical(running.state, state) &&
        running.generation == generation) {
      await running.future;
      return;
    }
    final future = state.refreshUser();
    _accountRead = (state: state, generation: generation, future: future);
    try {
      await future;
    } finally {
      if (identical(_accountRead?.future, future)) _accountRead = null;
    }
  }

  Future<void> open([String? kind, Map<String, dynamic>? account]) async {
    if (busy) return;
    final state = AppScope.of(context);
    if (!state.loggedIn) return;
    final useCurrentAccount = kind == null;
    final navigator = Navigator.of(context);
    final customer = state.api.userId;
    final generation = state.api.sessionGeneration;
    final tab = state.tabIndex;
    final departure = _routeDeparture;
    bool canOpen() =>
        navigator.mounted &&
        identical(AppScope.of(context), state) &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        state.api.userId == customer &&
        state.loggedIn &&
        (!useCurrentAccount ||
            (state.api.sessionGeneration == generation &&
                state.tabIndex == tab &&
                _routeDeparture == departure));

    setState(() => busy = true);
    try {
      if (useCurrentAccount) {
        if (textValue(state.account['id']).isEmpty) {
          try {
            await _refreshAccounts(state);
          } catch (_) {
            if (mounted && canOpen()) {
              showMessage(context, state.t('account_not_exist'));
            }
            return;
          }
        }
        if (!mounted || !canOpen()) return;
        account = state.account;
        final type = account['type'];
        if (![0, 1, 4].contains(type) || textValue(account['id']).isEmpty) {
          showMessage(context, state.t('account_not_exist'));
          return;
        }
        kind = type == 1 ? 'simulation' : 'real';
      }
      if (kind == 'wallet' && account == null) account = {};
      if (account == null) {
        if (mounted) showMessage(context, state.t('account_not_exist'));
        return;
      }
      if (!useCurrentAccount &&
          kind != 'wallet' &&
          (textValue(state.account['id']) != textValue(account['id']) ||
              state.account['type'] != account['type'] ||
              state.account['platform'] != account['platform'])) {
        await state.switchAccount(account);
      }
      if (!mounted || !canOpen()) return;
      if (kind != 'wallet' &&
          (textValue(state.account['id']) != textValue(account['id']) ||
              state.account['type'] != account['type'] ||
              state.account['platform'] != account['platform'])) {
        return;
      }
      await navigator.pushNamed(
        widget.modern ? '/mine/wallet/info2' : '/mine/wallet/info',
        arguments: {
          'kind': kind,
          'type': kind == 'wallet' ? 'wallet' : 'real',
          'walletId': textValue(account['id']),
          'accountType': kind == 'wallet'
              ? (widget.modern ? 10 : '')
              : account['type'],
          'platform': account['platform'],
        },
      );
    } catch (error) {
      if (mounted && (!useCurrentAccount || canOpen())) {
        showMessage(context, '$error');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.loggedIn) return const SizedBox.shrink();
    bool realType(dynamic value) => value == 0 || value == 4;
    final real = realType(state.account['type'])
        ? state.account
        : state.accounts.where((a) => a['type'] == 0).firstOrNull ??
              state.accounts.where((a) => a['type'] == 4).firstOrNull;
    final simulation = state.accounts.where((a) => a['type'] == 1).firstOrNull;
    final wallets = asMaps(state.wallet['Wallet']);
    final walletAmount = wallets.isEmpty
        ? null
        : wallets.fold<num>(0, (sum, a) {
            final balance = num.tryParse('${a['balance']}');
            return balance == null || !balance.isFinite ? sum : sum + balance;
          });
    String accountLabel(Map<String, dynamic>? account, String key) {
      final label = textValue(account?['label']);
      return label.isEmpty ? state.t(key) : label;
    }

    final rows =
        <
          ({
            String kind,
            String label,
            Map<String, dynamic>? account,
            dynamic available,
          })
        >[
          (
            kind: 'real',
            label: accountLabel(real, 'AccountList.real_account'),
            account: real,
            available: (real ?? {})[widget.modern ? 'margin_free' : 'equity'],
          ),
          (
            kind: 'simulation',
            label: accountLabel(simulation, 'simulation_account'),
            account: simulation,
            available:
                (simulation ?? {})[widget.modern ? 'margin_free' : 'equity'],
          ),
          (
            kind: 'wallet',
            label: state.t('AccountList.wallet_account'),
            account: wallets.firstOrNull,
            available: walletAmount,
          ),
        ];
    if (!widget.modern) {
      return Container(
        key: const ValueKey('accountlist-classic'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            for (final row in rows)
              InkWell(
                onTap: busy ? null : () => open(row.kind, row.account),
                child: Container(
                  height: 42,
                  decoration: BoxDecoration(
                    color:
                        row.kind != 'wallet' &&
                            row.account?['is_current'] == true
                        ? configuredColor(context, 'var(--color-bg-card)')
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: configuredColor(
                            context,
                            'var(--color-bg-card)',
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: S86Image(
                          'assets/images/profile/account-${row.kind == 'real'
                              ? 'real'
                              : row.kind == 'simulation'
                              ? 'bonus'
                              : 'wallet'}${row.account?['is_current'] == true ? '' : '-inactive'}.svg',
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              row.kind == 'real'
                                  ? state.t('AccountList.real_account')
                                  : row.kind == 'simulation'
                                  ? state.t('simulation_account')
                                  : state.t('AccountList.wallet_account'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14),
                            ),
                            if (row.kind != 'wallet' &&
                                row.account?['is_current'] == true)
                              Text(
                                state.t('AccountList.current'),
                                style: TextStyle(
                                  fontSize: 9,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 118),
                        child: Text(
                          row.kind == 'real' &&
                                  row.account?['is_active'] == false
                              ? state.t('AccountList.pending_activation')
                              : configuredAmount(row.available),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: Color(0xff8b929d),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          InkWell(
            onTap: busy ? null : open,
            child: SizedBox(
              height: 24,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      state.t('AccountList_2.title'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (busy)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  else
                    const Icon(
                      Icons.chevron_right,
                      size: 14,
                      color: Color(0xff8b929d),
                    ),
                ],
              ),
            ),
          ),
          for (final row in rows) ...[
            const SizedBox(height: 16),
            InkWell(
              onTap: busy ? null : () => open(row.kind, row.account),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: configuredColor(context, 'var(--color-bg-card)'),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        shape: BoxShape.circle,
                      ),
                      child: const S86Image(
                        'assets/images/profile/account-list-2-icon.svg',
                        width: 14,
                        height: 14,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${row.label}${row.kind != 'wallet' && row.account?['id'] != null ? ' (${row.account!['id']})' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 138),
                      child: Text(
                        '${state.t('AccountList_2.available')} ${num.tryParse('${row.available}') == null ? '--' : configuredAmount(row.available)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).textTheme.bodySmall?.color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.data, required this.style});
  final Map<String, dynamic> data;
  final String style;
  @override
  Widget build(BuildContext context) => ConfiguredReadCard(
    keepContentOnError: true,
    read: (context) async => asMap(
      await AppScope.of(
        context,
      ).api.get('/violet/api/taskcenter/get_partner_summary'),
    ),
    builder: (context, summary) =>
        _PartnerAccountCard(style: style, summary: summary),
  );
}

class _PartnerAccountCard extends StatelessWidget {
  const _PartnerAccountCard({required this.style, required this.summary});
  final String style;
  final Map<String, dynamic> summary;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        a = AppScope.of(context).account,
        t = AppScope.of(context).t;
    final third = style == 'account_3',
        fourth = style == 'account_4',
        second = style == 'account_2';
    final color = Theme.of(context).colorScheme.onSurface;
    String fixedAmount(dynamic raw, String fallback) {
      final value = num.tryParse(textValue(raw));
      return value != null && value.isFinite
          ? value.toStringAsFixed(2)
          : fallback;
    }

    final marginLevel = textValue(a['margin_level']);
    final values = [
      app.loggedIn ? fixedAmount(a['balance'], '--') : '--',
      app.loggedIn && marginLevel.isNotEmpty ? marginLevel : '--',
      app.loggedIn ? fixedAmount(a['float_profit'], '--') : '--',
    ];
    void manage() => openLink(context, '/mine/account');
    void invite() => unawaited(openAgentInvite(context));
    Future<void> risk() => showConfiguredMarginRiskSheet(context);
    Widget metric(
      String title,
      String value, {
      double size = 16,
      bool white = false,
      Color? valueColor,
      CrossAxisAlignment alignment = CrossAxisAlignment.start,
      VoidCallback? onTap,
    }) => InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: alignment,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            t(title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: white
                  ? Colors.white70
                  : configuredColor(context, 'var(--color-text-3)'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w600,
              color: valueColor ?? (white ? Colors.white : color),
            ),
          ),
        ],
      ),
    );
    Widget metrics({bool white = false}) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: metric(
            'Account.account_equity',
            values[0],
            white: white,
            alignment: second
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: metric(
            'Account.margin_level',
            values[1],
            white: white,
            alignment: second
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            onTap: risk,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: metric(
            'Account.floating_profit_loss',
            values[2],
            valueColor: second ? Theme.of(context).colorScheme.primary : null,
            white: white,
            alignment: second
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
          ),
        ),
      ],
    );
    String commission(String key) => app.loggedIn
        ? fixedAmount(summary[key], '0.00')
        : fourth
        ? '0.00'
        : '--';
    final total = commission('total_commission_amount'),
        available = commission('available_commission_amount'),
        withdrawn = commission('withdraw_commission_amount');
    Widget capsuleInvite() => Center(
      child: SizedBox(
        height: fourth ? 30 : 36,
        child: TextButton(
          key: ValueKey('$style-invite'),
          onPressed: invite,
          style: TextButton.styleFrom(
            minimumSize: Size(fourth ? 90 : 150, fourth ? 30 : 36),
            padding: EdgeInsets.symmetric(horizontal: fourth ? 24 : 10),
            backgroundColor: fourth
                ? configuredColor(context, 'var(--color-bg-card)')
                : Theme.of(context).colorScheme.primary,
            foregroundColor: fourth ? color : Colors.white,
            shape: const StadiumBorder(),
            textStyle: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(fontSize: fourth ? 12 : 14),
          ),
          child: Text('${t('Account.go_invite')}${fourth ? ' ↗' : ''}'),
        ),
      ),
    );
    Widget inviteButton({bool outlined = false}) => SizedBox(
      height: 44,
      child: OutlinedButton(
        key: ValueKey('$style-invite'),
        onPressed: invite,
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xff8b929d),
          side: BorderSide(color: Theme.of(context).dividerColor),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text('${t('Account.go_invite')} ↗'),
      ),
    );
    Widget rebateRows() => Row(
      children: [
        Expanded(
          child: metric(
            third || second ? 'rebate_total' : 'Account.total_revenue',
            total,
            size: third ? 15 : 16,
            alignment: second
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: metric(
            third || second ? 'rebate_earned' : 'Account.enable_draw',
            third || second ? withdrawn : available,
            size: third ? 15 : 16,
            alignment: second
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: metric(
            third || second ? 'rebate_pending' : 'Account.has_draw',
            third || second ? available : withdrawn,
            size: third ? 15 : 16,
            alignment: second
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
          ),
        ),
      ],
    );
    Widget top;
    if (third) {
      top = Container(
        key: const ValueKey('account_3-gradient'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: [0, .685, 1],
            colors: [Color(0xff0b0a01), Color(0xff0b0802), Color(0xffdf9815)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: metric(
                    'Account.account_equity',
                    values[0],
                    size: 22,
                    white: true,
                  ),
                ),
                IconButton(
                  key: ValueKey('$style-manage'),
                  onPressed: manage,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black.withValues(alpha: .35),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const S86Image(
                    'assets/images/profile/account3/chart-trend.svg',
                    width: 16,
                    height: 16,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: metric(
                    'Account.margin_level',
                    values[1],
                    white: true,
                    onTap: risk,
                  ),
                ),
                Expanded(
                  child: metric(
                    'Account.floating_profit_loss',
                    values[2],
                    white: true,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    } else if (fourth) {
      final floatValue = num.tryParse(values[2]) ?? 0;
      top = Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          t('Account.account_equity'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: configuredColor(
                              context,
                              'var(--color-text-3)',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        key: ValueKey('$style-manage'),
                        onTap: manage,
                        child: Text(
                          '⇌',
                          style: TextStyle(
                            fontSize: 12,
                            color: configuredColor(
                              context,
                              'var(--color-text-3)',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    values[0],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: metric(
                'Account.margin_level',
                values[1],
                alignment: CrossAxisAlignment.end,
                onTap: risk,
              ),
            ),
            const SizedBox(width: 24),
            Flexible(
              child: metric(
                'Account.floating_profit_loss',
                values[2],
                alignment: CrossAxisAlignment.end,
                valueColor: floatValue > 0
                    ? configuredRawColor(context, 'var(--color-up)')
                    : floatValue < 0
                    ? configuredRawColor(context, 'var(--color-down)')
                    : color,
              ),
            ),
          ],
        ),
      );
    } else {
      top = Padding(
        padding: EdgeInsets.fromLTRB(
          second ? 16 : 10,
          second ? 31 : 16,
          second ? 18 : 16,
          second ? 0 : 14,
        ),
        child: Column(
          children: [
            if (second)
              Row(
                children: [
                  if (textValue(a['icon']).isNotEmpty) ...[
                    S86Image(textValue(a['icon']), width: 24, height: 24),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      textValue(a['label'], '--'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (a['id'] != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '(${a['id']})',
                      style: TextStyle(
                        fontSize: 12,
                        color: configuredColor(context, 'var(--color-text-3)'),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  InkWell(
                    key: ValueKey('$style-manage'),
                    onTap: manage,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const S86Image(
                          'assets/images/profile/change_icon.svg',
                          width: 15,
                          height: 15,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          t('Account.manage'),
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            else
              Row(
                children: [
                  if (textValue(a['icon']).isNotEmpty) ...[
                    S86Image(
                      textValue(a['icon']),
                      width: second ? 24 : 20,
                      height: second ? 24 : 20,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      '${textValue(a['label'], '--')}${second && a['id'] != null ? ' (${a['id']})' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    key: ValueKey('$style-manage'),
                    onPressed: manage,
                    child: Text(t('Account.manage')),
                  ),
                ],
              ),
            SizedBox(height: second ? 28 : 10),
            metrics(),
          ],
        ),
      );
    }
    Widget rebates;
    if (fourth) {
      final all = num.tryParse(total);
      Widget bar(String label, String amount, Color ink) {
        final value = num.tryParse(amount);
        final ratio =
            value != null &&
                all != null &&
                value.isFinite &&
                all.isFinite &&
                all > 0
            ? (value / all).clamp(0.0, 1.0).toDouble()
            : 0.0;
        return Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${t(label)}（${(ratio * 1000).round() / 10 % 1 == 0 ? ((ratio * 1000).round() / 10).toInt() : (ratio * 1000).round() / 10}%）',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xff8b929d),
                      ),
                    ),
                  ),
                  Text(
                    '\$$amount',
                    style: TextStyle(
                      fontSize: 15,
                      color: ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 6,
                  color: ink,
                  backgroundColor: configuredColor(
                    context,
                    'var(--color-bg-card)',
                  ),
                ),
              ),
            ],
          ),
        );
      }

      rebates = Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('Account.my_rebates'),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${t('Account.total')} \$$total',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
            bar('Account.enable_draw', available, const Color(0xff009e4a)),
            bar('Account.has_draw', withdrawn, const Color(0xfff4a261)),
            const SizedBox(height: 20),
            capsuleInvite(),
          ],
        ),
      );
    } else {
      rebates = Container(
        padding: second
            ? const EdgeInsets.fromLTRB(16, 8, 18, 14)
            : EdgeInsets.all(third ? 16 : 14),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          borderRadius: BorderRadius.circular(third ? 14 : 8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (second) ...[
                  Text(
                    t('Account.my_rebates'),
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: Theme.of(context).dividerColor,
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      t('Account.my_rebates'),
                      style: TextStyle(
                        fontSize: third ? 16 : 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (!third && !second)
                  TextButton(
                    onPressed: invite,
                    child: Text(t('Account.go_invite')),
                  ),
              ],
            ),
            SizedBox(height: second ? 6 : 16),
            rebateRows(),
            if (third) ...[const SizedBox(height: 16), inviteButton()],
            if (second) ...[const SizedBox(height: 16), capsuleInvite()],
          ],
        ),
      );
    }
    return Container(
      key: ValueKey('$style-card'),
      decoration: BoxDecoration(
        color: fourth
            ? configuredColor(context, 'var(--color-bg-card-2)')
            : Colors.transparent,
        image: second
            ? DecorationImage(
                image: AssetImage(
                  'packages/s86_app/assets/images/profile/account_bg${Theme.of(context).brightness == Brightness.dark ? '_dark' : ''}.png',
                ),
                fit: BoxFit.fill,
              )
            : null,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          top,
          if (third)
            const SizedBox(height: 10)
          else if (!second)
            Divider(
              height: .5,
              thickness: .5,
              color: Theme.of(context).dividerColor,
            ),
          rebates,
        ],
      ),
    );
  }
}

Future<void> showConfiguredMarginRiskSheet(
  BuildContext context, {
  Map<String, dynamic>? metrics,
  Listenable? metricsListenable,
  Map<String, dynamic> Function()? readMetrics,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ConfiguredReadCard(
    keepContentOnError: true,
    read: (context) async => asMap(
      await AppScope.of(
        context,
      ).api.get('/violet/api/transaction/transaction_group/detail'),
    ),
    builder: (context, group) {
      Widget content() => _MarginRiskCard(
        ratio: textValue(
          asMaps(
            group['margin_ratio_list'],
          ).firstOrNull?['margin_stop_out_ratio'],
          '50',
        ),
        metrics: readMetrics?.call() ?? metrics,
      );
      return metricsListenable == null
          ? content()
          : ListenableBuilder(
              listenable: metricsListenable,
              builder: (_, _) => content(),
            );
    },
  ),
);

class _MarginRiskCard extends StatefulWidget {
  const _MarginRiskCard({this.ratio = '50', this.metrics});
  final String ratio;
  final Map<String, dynamic>? metrics;
  @override
  State<_MarginRiskCard> createState() => _MarginRiskCardState();
}

class _MarginRiskCardState extends State<_MarginRiskCard> {
  bool _details = false;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), t = AppScope.of(context).t;
    final metrics = widget.metrics ?? app.account;
    final rawLevel = num.tryParse(
      textValue(metrics['margin_level']).replaceAll('%', ''),
    );
    final level = rawLevel != null && rawLevel.isFinite ? rawLevel : null;
    final used = num.tryParse(
      textValue(metrics['margin_used'] ?? metrics['margin']),
    );
    final index = used == 0 || level != null && level >= 150
        ? 1
        : level == null
        ? 0
        : level >= 100
        ? 2
        : level >= 50
        ? 3
        : 4;
    const states = ['', 'safe', 'warning', 'dangerous', 'close'];
    const colors = [
      Color(0xff8b929d),
      Color(0xff009e4a),
      Color(0xfff2793e),
      Color(0xffea394c),
      Color(0xffd91a17),
    ];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t(
                        _details
                            ? 'margin_level_detail_title'
                            : 'margin_description',
                      ),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                t('margin_level_tips'),
                style: const TextStyle(fontSize: 12, color: Color(0xff8b929d)),
              ),
              const SizedBox(height: 22),
              if (!_details) ...[
                if (index != 0)
                  S86Image(
                    'assets/images/common/margin_risk_img_$index.png',
                    width: 275,
                    height: 137,
                  ),
                Text(
                  index == 0 ? '--' : t('margin_level_${states[index]}'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, color: colors[index]),
                ),
                Text(
                  t('margin_level_current_status'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 10),
                ),
                const SizedBox(height: 16),
                Text(
                  index == 0
                      ? '--'
                      : t('margin_level_status_${states[index]}_desc'),
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => setState(() => _details = true),
                  child: Text(t('margin_level_status_detail')),
                ),
                for (final key in ['first', 'second', 'third']) ...[
                  const SizedBox(height: 16),
                  Text(
                    t('margin_level_question_$key'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    t(
                      'margin_level_answer_$key',
                      args: key == 'first' ? {'ratio': widget.ratio} : null,
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ] else
                for (var i = 1; i <= 4; i++) ...[
                  const SizedBox(height: 16),
                  Text(
                    t('margin_level_${states[i]}'),
                    style: TextStyle(
                      color: colors[i],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    t('margin_level_detail_${states[i]}_desc'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('margin_level_i_understand')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewsCard extends StatefulWidget {
  const _NewsCard({required this.style, this.titleColor});
  final String style;
  final dynamic titleColor;
  @override
  State<_NewsCard> createState() => _NewsCardState();
}

class _NewsCardState extends State<_NewsCard> {
  Future<dynamic>? future;
  String _requestContext = '';
  Object? _appOwner;
  int _zone = 8;
  bool get _modern => widget.style == 'newslist_2';
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final current = '${app.locale}:${app.api.sessionGeneration}';
    if (current == _requestContext && identical(_appOwner, app)) return;
    _appOwner = app;
    _requestContext = current;
    future = _request();
  }

  Future<dynamic> _request() async {
    final app = AppScope.of(context);
    final language = app.locale == 'zh-TW' ? 'zh-Hant' : app.locale;
    final preferences = await SharedPreferences.getInstance();
    _zone = preferences.getInt('s86.timezone') ?? 8;
    return app.api.get(
      '/violet/api/content/news/list',
      query: {'offset': 0, 'limit': 4, 'lang': language},
    );
  }

  String _time(dynamic value) {
    final raw = num.tryParse(textValue(value));
    if (raw == null || !raw.isFinite || raw <= 0) return '';
    final milliseconds = raw > 1000000000000
        ? raw.toInt()
        : (raw * 1000).toInt();
    return DateFormat('yyyy-MM-dd HH:mm').format(
      DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
        isUtc: true,
      ).add(Duration(hours: _zone)),
    );
  }

  void _more() {
    final state = AppScope.of(context);
    final discover = state.tabs
        .map((tab) => asMap(tab['page']))
        .where((page) => page['router'] == '/tab')
        .firstOrNull;
    final tabs = asMaps(asMap(discover?['nav'])['tabs']);
    final index = tabs.indexWhere(
      (tab) => textValue(
        tab['router'] ?? asMap(tab['page'])['router'],
      ).startsWith('/news'),
    );
    openLink(
      context,
      index < 0 ? '/news' : '/tab',
      params: index < 0 ? null : {'tabIndex': '$index'},
    );
  }

  Widget _header() {
    final app = AppScope.of(context);
    return Padding(
      padding: _modern
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(10, 12, 10, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              app.t('NewsList.information'),
              style: TextStyle(
                fontSize: _modern ? 16 : 18,
                color: _modern
                    ? null
                    : configuredColor(context, widget.titleColor),
                fontWeight: _modern ? FontWeight.w500 : FontWeight.w700,
              ),
            ),
          ),
          InkWell(
            key: const ValueKey('home-news-more'),
            onTap: _more,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                app.t('NewsList.more'),
                style: TextStyle(
                  fontSize: _modern ? 12 : 14,
                  color: configuredColor(context, 'var(--color-text-2)'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _item(Map<String, dynamic> item, int index) {
    final title = Text(
      textValue(item['title']),
      maxLines: _modern ? 2 : 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        height: 1.2,
        fontWeight: _modern ? FontWeight.w500 : FontWeight.w400,
      ),
    );
    final picture = textValue(item['pic_url']);
    final date = _time(item['publish_time']);
    final muted = configuredColor(context, 'var(--color-text-3)');
    Widget thumbnail(double width, double height, double corner) => ClipRRect(
      borderRadius: BorderRadius.circular(corner),
      child: S86Image(
        picture,
        key: ValueKey('home-news-image-$index'),
        width: width,
        height: height,
        fit: BoxFit.cover,
      ),
    );
    final time = Text(
      date,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: muted),
    );
    return InkWell(
      key: ValueKey('home-news-item-$index'),
      onTap: () =>
          openLink(context, '/news/detail', params: {'id': '${item['id']}'}),
      child: _modern
          ? Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (picture.isNotEmpty) ...[
                    thumbnail(80, 80, 10),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        title,
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 16,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.access_time, size: 12, color: muted),
                                const SizedBox(width: 4),
                                Flexible(child: time),
                              ],
                            ),
                            Text(
                              '${num.tryParse(textValue(item['view_count'])) ?? 0}${AppScope.of(context).t('NewsList_2.reads')}',
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : Container(
              padding: const EdgeInsets.symmetric(vertical: 20),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: configuredColor(context, 'var(--color-bg-2)'),
                    width: .5,
                  ),
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: picture.isEmpty ? 0 : 70,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [title, const SizedBox(height: 6), time],
                        ),
                      ),
                    ),
                    if (picture.isNotEmpty) ...[
                      const SizedBox(width: 16),
                      thumbnail(constraints.maxWidth * .3, 70, 5),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      final waiting = snapshot.connectionState != ConnectionState.done;
      final items = waiting
          ? <Map<String, dynamic>>[]
          : asMaps(asMap(snapshot.data)['list']).take(4).toList();
      if (!waiting && !snapshot.hasError && items.isEmpty && !_modern) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: _modern
            ? const EdgeInsets.fromLTRB(12, 12, 12, 23)
            : EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(),
            if (waiting)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            if (!waiting && snapshot.hasError)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Expanded(child: Text('资讯加载失败')),
                    TextButton.icon(
                      onPressed: () => setState(() {
                        future = _request();
                      }),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              ),
            if (!waiting && !snapshot.hasError)
              Padding(
                padding: _modern
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 15),
                child: Column(
                  children: [
                    for (var i = 0; i < items.length; i++) _item(items[i], i),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _LocalCategoryCard extends StatefulWidget {
  const _LocalCategoryCard({required this.payload});
  final Map<String, dynamic> payload;
  @override
  State<_LocalCategoryCard> createState() => _LocalCategoryCardState();
}

class _LocalCategoryCardState extends State<_LocalCategoryCard> {
  String _value = '';
  @override
  Widget build(BuildContext context) => MarketCategoryTabs(
    payload: widget.payload,
    value: _value,
    onChanged: (value) => setState(() => _value = value),
  );
}
