// Ghost — Browser Tool using Puppeteer
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:puppeteer/puppeteer.dart' as puppeteer;
import 'package:logging/logging.dart';

import 'fs.dart';
import 'registry.dart';

final _log = Logger('Ghost.Tools.Browser');

/// Tool for interacting with a headless browser (navigation, UI tests, DOM/console debugging, screenshots).
class BrowserTool extends Tool {
  BrowserTool();

  @override
  String get name => 'browser';

  @override
  String get description =>
      'Interacts with a headless web browser to navigate pages, wait for selectors, click elements, fill forms, inspect interactive DOM elements, capture console logs, take screenshots, and read text.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'action': {
            'type': 'string',
            'enum': [
              'goto',
              'waitForSelector',
              'click',
              'type',
              'getText',
              'evaluate',
              'inspectDom',
              'getConsoleLogs',
              'getPageInfo',
              'screenshot',
            ],
            'description': 'The action to perform in the browser.',
          },
          'url': {
            'type': 'string',
            'description': 'The URL to navigate to (required for goto).',
          },
          'selector': {
            'type': 'string',
            'description':
                'The CSS selector for waitForSelector, click, type, or getText.',
          },
          'text': {
            'type': 'string',
            'description': 'The text to type (required for type action).',
          },
          'expression': {
            'type': 'string',
            'description': 'The JS expression to evaluate (required for evaluate).',
          },
          'path': {
            'type': 'string',
            'description':
                'Relative workspace path for screenshot (defaults to .ghost/screenshots/screenshot_<ts>.png).',
          },
          'timeoutMs': {
            'type': 'integer',
            'description': 'Optional timeout in milliseconds for waitForSelector (default: 5000).',
          },
        },
        'required': ['action'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) {
    final action = input['action'] as String?;
    switch (action) {
      case 'goto':
        return 'Navigating to ${input['url']}';
      case 'waitForSelector':
        return 'Waiting for ${input['selector']}';
      case 'click':
        return 'Clicking ${input['selector']}';
      case 'type':
        return 'Typing into ${input['selector']}';
      case 'getText':
        return 'Reading text from ${input['selector'] ?? 'page'}';
      case 'evaluate':
        return 'Evaluating JS snippet';
      case 'inspectDom':
        return 'Inspecting interactive DOM elements';
      case 'getConsoleLogs':
        return 'Reading browser console logs';
      case 'getPageInfo':
        return 'Reading page URL & title';
      case 'screenshot':
        return 'Capturing screenshot';
      default:
        return 'Browser action: $action';
    }
  }

  puppeteer.Browser? _browser;
  puppeteer.Page? _page;
  bool? _lastHeadless;
  final List<String> _consoleLogs = [];
  StreamSubscription<puppeteer.ConsoleMessage>? _consoleSub;
  StreamSubscription<dynamic>? _errorSub;

  void _recordConsole(String entry) {
    _consoleLogs.add(entry);
    if (_consoleLogs.length > 80) {
      _consoleLogs.removeAt(0);
    }
  }

  Future<void> _ensureBrowser(bool headless) async {
    if (_browser != null && _lastHeadless != headless) {
      _log.info('Closing browser because headless mode changed from $_lastHeadless to $headless');
      await close();
    }

    if (_browser == null) {
      _log.info('Launching browser (headless: $headless)...');
      _browser = await puppeteer.puppeteer.launch(
        headless: headless,
        args: headless ? ['--headless=new'] : [],
      );
      _page = await _browser!.newPage();
      _consoleSub = _page!.onConsole.listen((msg) {
        _recordConsole('[${msg.typeName}] ${msg.text ?? ''}');
      });
      _errorSub = _page!.onError.listen((err) {
        _recordConsole('[pageError] $err');
      });
      _lastHeadless = headless;
    }
  }

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final action = input['action'] as String?;
    if (action == null) {
      return const ToolResult.error('Missing required parameter: action');
    }

    try {
      await _ensureBrowser(context.browserHeadless);
      final page = _page!;

      switch (action) {
        case 'goto':
          final url = input['url'] as String?;
          if (url == null) return const ToolResult.error('Missing url for goto');
          _consoleLogs.clear();
          await page.goto(url, wait: puppeteer.Until.networkIdle);
          return ToolResult(output: 'Successfully navigated to $url');

        case 'waitForSelector':
          final selector = input['selector'] as String?;
          if (selector == null) {
            return const ToolResult.error('Missing selector for waitForSelector');
          }
          final timeoutMs = (input['timeoutMs'] as num?)?.toInt() ?? 5000;
          await page.waitForSelector(
            selector,
            timeout: Duration(milliseconds: timeoutMs.clamp(200, 30000)),
          );
          return ToolResult(output: 'Selector "$selector" is present');

        case 'click':
          final selector = input['selector'] as String?;
          if (selector == null) {
            return const ToolResult.error('Missing selector for click');
          }
          await page.click(selector);
          await Future<void>.delayed(const Duration(milliseconds: 500));
          return ToolResult(output: 'Clicked on $selector');

        case 'type':
          final selector = input['selector'] as String?;
          final text = input['text'] as String?;
          if (selector == null || text == null) {
            return const ToolResult.error('Missing selector or text for type');
          }
          await page.type(selector, text);
          return ToolResult(output: 'Typed text into $selector');

        case 'getText':
          final selector = input['selector'] as String?;
          if (selector != null) {
            final text = await page.$eval<String?>(selector, 'el => el.textContent');
            return ToolResult(output: (text ?? '').toString().trim());
          } else {
            final text = await page.$eval<String?>('body', 'el => el.innerText');
            return ToolResult(output: (text ?? '').toString().trim());
          }

        case 'evaluate':
          final expression = input['expression'] as String?;
          if (expression == null) {
            return const ToolResult.error('Missing expression for evaluate');
          }
          final result = await page.evaluate<dynamic>(expression);
          return ToolResult(output: jsonEncode(result));

        case 'inspectDom':
          final summary = await page.evaluate<dynamic>('''() => {
            const pick = (sel, limit) => Array.from(document.querySelectorAll(sel))
              .slice(0, limit)
              .map(el => ({
                tag: el.tagName.toLowerCase(),
                id: el.id || undefined,
                type: el.getAttribute('type') || undefined,
                text: (el.innerText || el.value || el.getAttribute('aria-label') || '').trim().slice(0, 80),
                href: el.getAttribute('href') || undefined,
              }));
            return {
              title: document.title,
              url: window.location.href,
              buttons: pick('button, [role="button"]', 20),
              inputs: pick('input, textarea, select', 20),
              links: pick('a[href]', 20),
            };
          }''');
          return ToolResult(output: const JsonEncoder.withIndent('  ').convert(summary));

        case 'getConsoleLogs':
          if (_consoleLogs.isEmpty) {
            return const ToolResult(output: '(no console logs or page errors captured)');
          }
          return ToolResult(output: _consoleLogs.join('\n'));

        case 'getPageInfo':
          final title = await page.title;
          return ToolResult(
            output: jsonEncode({
              'url': page.url,
              'title': title ?? '',
            }),
          );

        case 'screenshot':
          final relPath = (input['path'] as String?)?.trim().isNotEmpty == true
              ? (input['path'] as String).trim()
              : p.join(
                  '.ghost',
                  'screenshots',
                  'screenshot_${DateTime.now().millisecondsSinceEpoch}.png',
                );
          final safePath = FileSystemTools.resolveSafePath(
            context.workspaceDir,
            relPath,
          );
          if (safePath == null) {
            return ToolResult.error(
              'Access denied: Path "$relPath" is outside the workspace directory.',
            );
          }
          final bytes = await page.screenshot();
          final outFile = File(safePath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(bytes);
          return ToolResult(
            output: 'Saved screenshot to $relPath (${bytes.length} bytes)',
            metadata: {'path': relPath, 'bytes': bytes.length},
          );

        default:
          return ToolResult.error('Unsupported action: $action');
      }
    } catch (e) {
      return ToolResult.error('Browser action failed: $e');
    }
  }

  /// Closes the underlying headless browser and console listeners.
  Future<void> close() async {
    await _consoleSub?.cancel();
    await _errorSub?.cancel();
    _consoleSub = null;
    _errorSub = null;
    if (_browser != null) {
      await _browser!.close();
      _browser = null;
      _page = null;
    }
  }
}

class BrowserTools {
  BrowserTools._();

  static void registerAll(ToolRegistry registry) {
    registry.register(BrowserTool());
  }
}
