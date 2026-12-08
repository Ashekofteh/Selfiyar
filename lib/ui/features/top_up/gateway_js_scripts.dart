/// Safe JavaScript builders and page instrumentation scripts injected into the
/// payment WebView.
library;

import 'dart:convert';

import '../../../core/finance/bank_card.dart';

String _jsStringLiteral(String value) => jsonEncode(value)
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// Builds the card autofill JavaScript with safe JSON-encoded string literals.
String buildAutoFillCardScript(SavedBankCard card) {
  final pan = _jsStringLiteral(card.cleanPan);
  final cvv2 = _jsStringLiteral(card.cvv2 ?? '');
  final expMonth = _jsStringLiteral(card.expMonth ?? '');
  final expYear = _jsStringLiteral(card.expYear ?? '');

  return '''
(function() {
  const pan = $pan;
  const cvv2 = $cvv2;
  const expMonth = $expMonth;
  const expYear = $expYear;

  function setVal(el, val) {
    if (!el || val === undefined || val === null) return false;
    // Never focus() or dispatch synthetic blur here. Raising the IME inside the
    // Flutter platform view while the consent dialog is dismissing races OEM
    // InputMethodManager implementations (Samsung/Xiaomi) and crashes the app.
    try {
      const proto = el instanceof HTMLSelectElement
          ? window.HTMLSelectElement.prototype
          : window.HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
      if (setter) {
        setter.call(el, val);
      } else {
        el.value = val;
      }
    } catch (_) {
      el.value = val;
    }
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return true;
  }

  function isVisible(el, doc) {
    try {
      const view = (doc && doc.defaultView) || window;
      const style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      return style
          ? (style.display !== 'none' && style.visibility !== 'hidden' && !el.disabled)
          : !el.disabled;
    } catch (_) {
      return !el.disabled;
    }
  }

  let panFilled = false;
  const allPanMatches = Array.from(document.querySelectorAll(
    'input:not([type="hidden"])[id*="pan" i], input:not([type="hidden"])[name*="pan" i], input:not([type="hidden"])[id*="card" i], input:not([type="hidden"])[name*="card" i]'
  )).filter(el => isVisible(el, document));

  if (allPanMatches.length === 4) {
    for (let i = 0; i < 4; i++) {
      setVal(allPanMatches[i], pan.substring(i * 4, (i + 1) * 4));
    }
    panFilled = true;
  }

  if (!panFilled) {
    const panSelectors = [
      '#CardNumber', '#cardNumber', '#cardnumber', '#pan', '#pan-input', '#txtCardNo', '#card_number',
      'input[autocomplete="cc-number"]',
      'input[name="CardNumber"]', 'input[name="cardNumber"]', 'input[name="pan"]', 'input[name="txtCardNo"]',
      'input[id*="card" i]:not([id*="pass" i]):not([id*="cvv" i]):not([id*="exp" i]):not([id*="pin" i])',
      'input[name*="card" i]:not([name*="pass" i]):not([name*="cvv" i]):not([name*="exp" i]):not([name*="pin" i])',
      'input[id*="pan" i]', 'input[name*="pan" i]',
      'input[placeholder*="کارت"]'
    ];
    for (const s of panSelectors) {
      const el = document.querySelector(s);
      if (el && el.type !== 'hidden' && !el.disabled) {
        setVal(el, pan);
        panFilled = true;
        break;
      }
    }
  }

  if (cvv2) {
    const cvvSelectors = [
      '#Cvv2', '#cvv2', '#cvv', '#txtCVV2', '#txtCvv2', '#cv2',
      'input[autocomplete="cc-csc"]',
      'input[id*="cvv" i]', 'input[name*="cvv" i]', 'input[id*="cv2" i]', 'input[name*="cv2" i]',
      'input[placeholder*="cvv" i]', 'input[placeholder*="CVV" i]', 'input[placeholder*="شناسایی"]'
    ];
    for (const s of cvvSelectors) {
      const el = document.querySelector(s);
      if (el && el.type !== 'hidden' && !el.disabled) {
        setVal(el, cvv2);
        break;
      }
    }
  }

  if (expMonth) {
    const mSelectors = [
      '#ExpireMonth', '#expMonth', '#month', '#txtExpMonth', '#txtMonth',
      'select[id*="month" i]', 'input[id*="month" i]', 'input[name*="month" i]', 'select[name*="month" i]',
      'input[placeholder*="ماه"]', 'select[id*="mah" i]', 'input[id*="mah" i]', 'input[name*="mah" i]'
    ];
    for (const s of mSelectors) {
      const el = document.querySelector(s);
      if (el && !el.disabled) {
        setVal(el, expMonth);
        break;
      }
    }
  }
  if (expYear) {
    const ySelectors = [
      '#ExpireYear', '#expYear', '#year', '#txtExpYear', '#txtYear',
      'select[id*="year" i]', 'input[id*="year" i]', 'input[name*="year" i]', 'select[name*="year" i]',
      'input[placeholder*="سال"]', 'select[id*="sal" i]', 'input[id*="sal" i]', 'input[name*="sal" i]'
    ];
    for (const s of ySelectors) {
      const el = document.querySelector(s);
      if (el && !el.disabled) {
        setVal(el, expYear);
        break;
      }
    }
  }
})();
''';
}

/// Builds the OTP autofill JavaScript with a safe JSON-encoded string literal.
String buildAutoFillOtpScript(String otp) {
  final encodedOtp = _jsStringLiteral(otp);
  return '''
(function() {
  const otp = $encodedOtp;
  function setVal(el, val) {
    if (!el || !val) return false;
    // No focus() and no synthetic blur: focusing would raise the keyboard right as
    // the SMS consent dialog closes, which crashes the IME on some OEM builds.
    // A direct property write plus input/change events is enough for the bank form.
    try {
      const proto = window.HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
      if (setter) {
        setter.call(el, val);
      } else {
        el.value = val;
      }
    } catch (_) {
      el.value = val;
    }
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return true;
  }

  function isVisible(el, doc) {
    try {
      const view = (doc && doc.defaultView) || window;
      const style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      return style
          ? (style.display !== 'none' && style.visibility !== 'hidden' && !el.disabled)
          : !el.disabled;
    } catch (_) {
      return !el.disabled;
    }
  }

  const selectors = [
    '#pin2', '#txtPin2', '#txtCardPin2', '#secondPassword', '#SecondPassword',
    '#pin', '#txtPassword', '#txtPin', '#otp', '#txtOtp', '#input-pin2',
    'input[autocomplete="one-time-code"]',
    'input[name="pin2" i]', 'input[id="pin2" i]',
    'input[name*="pin2" i]', 'input[id*="pin2" i]',
    'input[name*="otp" i]', 'input[id*="otp" i]',
    'input[name*="secondpass" i]', 'input[id*="secondpass" i]',
    'input[name*="secondpin" i]', 'input[id*="secondpin" i]',
    'input[placeholder*="رمز دوم" i]', 'input[placeholder*="رمز پویا" i]', 'input[placeholder*="رمز اینترنتی" i]',
    'input[aria-label*="رمز دوم" i]', 'input[aria-label*="رمز پویا" i]',
    'input[placeholder*="رمز" i]:not([placeholder*="کارت" i]):not([placeholder*="cvv" i]):not([placeholder*="تاریخ" i])'
  ];

  // Bounded recursion: 4 is the deepest real-world bank iframe nesting observed
  // in Iranian gateways.
  function fillInDoc(doc, depth) {
    if (!doc || depth > 4) return false;
    for (const s of selectors) {
      try {
        const el = doc.querySelector(s);
        if (!el || el.type === 'hidden' || el.disabled) continue;
        if (!isVisible(el, doc)) continue;
        setVal(el, otp);
        return true;
      } catch(_) {}
    }
    let iframes = [];
    try {
      iframes = doc.querySelectorAll('iframe');
    } catch(_) {
      return false;
    }
    for (const ifr of iframes) {
      // Cross-origin frames throw on contentDocument/contentWindow access; that is
      // expected and must never escape this function.
      try {
        const subDoc = ifr.contentDocument || (ifr.contentWindow && ifr.contentWindow.document);
        if (subDoc && fillInDoc(subDoc, depth + 1)) return true;
      } catch(_) {}
    }
    return false;
  }

  return fillInDoc(document, 0);
})();
''';
}

/// Instrumentation script injected on payment and Sekaad pages to capture card
/// fields, detect OTP prompts, bridge Sekaad redirects, and detect portal return.
const String kGatewayInjectionScript = r'''
(function() {
  function toEngDigits(str) {
    if (!str) return '';
    const fa = ['۰','۱','۲','۳','۴','۵','۶','۷','۸','۹'];
    const ar = ['٠','١','٢','٣','٤','٥','٦','٧','٨','٩'];
    let res = str.toString();
    for (let i = 0; i < 10; i++) {
      res = res.replaceAll(fa[i], i.toString()).replaceAll(ar[i], i.toString());
    }
    return res;
  }

  function cleanDigits(val) {
    return toEngDigits(val).replace(/\D/g, '');
  }

  function captureFormValues() {
    let pan = '';
    const allPanMatches = Array.from(document.querySelectorAll(
      'input:not([type="hidden"])[id*="pan" i], input:not([type="hidden"])[name*="pan" i], input:not([type="hidden"])[id*="card" i], input:not([type="hidden"])[name*="card" i]'
    )).filter(el => {
      const style = window.getComputedStyle ? window.getComputedStyle(el) : null;
      return style ? (style.display !== 'none' && style.visibility !== 'hidden') : true;
    });

    if (allPanMatches.length === 4) {
      let combined = '';
      for (let i = 0; i < 4; i++) {
        combined += cleanDigits(allPanMatches[i].value);
      }
      if (combined.length === 16) {
        pan = combined;
      }
    }

    if (pan.length !== 16) {
      const panSelectors = [
        '#CardNumber', '#cardNumber', '#cardnumber', '#pan', '#pan-input', '#txtCardNo', '#card_number',
        'input[autocomplete="cc-number"]',
        'input[name="CardNumber"]', 'input[name="cardNumber"]', 'input[name="pan"]', 'input[name="txtCardNo"]',
        'input[id*="card" i]:not([id*="pass" i]):not([id*="cvv" i]):not([id*="exp" i]):not([id*="pin" i])',
        'input[name*="card" i]:not([name*="pass" i]):not([name*="cvv" i]):not([name*="exp" i]):not([name*="pin" i])',
        'input[id*="pan" i]', 'input[name*="pan" i]',
        'input[placeholder*="کارت"]'
      ];
      for (const s of panSelectors) {
        const el = document.querySelector(s);
        if (el && el.type !== 'hidden') {
          const val = cleanDigits(el.value);
          if (val.length === 16) {
            pan = val;
            break;
          }
        }
      }
    }

    let cvv2 = '';
    const cvvSelectors = [
      '#Cvv2', '#cvv2', '#cvv', '#txtCVV2', '#txtCvv2', '#cv2',
      'input[autocomplete="cc-csc"]',
      'input[id*="cvv" i]', 'input[name*="cvv" i]', 'input[id*="cv2" i]', 'input[name*="cv2" i]',
      'input[placeholder*="cvv" i]', 'input[placeholder*="CVV" i]', 'input[placeholder*="شناسایی"]'
    ];
    for (const s of cvvSelectors) {
      const el = document.querySelector(s);
      if (el && el.type !== 'hidden') {
        const val = cleanDigits(el.value);
        if (val.length >= 3 && val.length <= 4) {
          cvv2 = val;
          break;
        }
      }
    }

    let expMonth = '';
    const mSelectors = [
      '#ExpireMonth', '#expMonth', '#month', '#txtExpMonth', '#txtMonth',
      'select[id*="month" i]', 'input[id*="month" i]', 'input[name*="month" i]', 'select[name*="month" i]',
      'input[placeholder*="ماه"]', 'select[id*="mah" i]', 'input[id*="mah" i]', 'input[name*="mah" i]'
    ];
    for (const s of mSelectors) {
      const el = document.querySelector(s);
      if (el) {
        const val = cleanDigits(el.value);
        if (val.length === 1 || val.length === 2) {
          expMonth = val.padStart(2, '0');
          break;
        }
      }
    }

    let expYear = '';
    const ySelectors = [
      '#ExpireYear', '#expYear', '#year', '#txtExpYear', '#txtYear',
      'select[id*="year" i]', 'input[id*="year" i]', 'input[name*="year" i]', 'select[name*="year" i]',
      'input[placeholder*="سال"]', 'select[id*="sal" i]', 'input[id*="sal" i]', 'input[name*="sal" i]'
    ];
    for (const s of ySelectors) {
      const el = document.querySelector(s);
      if (el) {
        let val = cleanDigits(el.value);
        if (val.length === 4 && val.startsWith('14')) val = val.substring(2);
        if (val.length === 2) {
          expYear = val;
          break;
        }
      }
    }

    if (pan.length === 16) {
      if (window.BankCardCaptureChannel) {
        window.BankCardCaptureChannel.postMessage(JSON.stringify({
          type: 'card_input',
          pan: pan,
          cvv2: cvv2,
          expMonth: expMonth,
          expYear: expYear
        }));
      }
    }
  }

  function attachListeners(doc, depth) {
    const root = doc || document;
    const level = depth || 0;
    if (!root || level > 4) return;

    if (level === 0) {
      root.querySelectorAll('input, select').forEach(el => {
        el.removeEventListener('change', captureFormValues);
        el.removeEventListener('blur', captureFormValues);
        el.addEventListener('change', captureFormValues);
        el.addEventListener('blur', captureFormValues);
      });

      root.querySelectorAll('form').forEach(form => {
        form.removeEventListener('submit', captureFormValues);
        form.addEventListener('submit', captureFormValues);
      });

      root.querySelectorAll('button, input[type="submit"], input[type="button"], a').forEach(btn => {
        btn.removeEventListener('click', captureFormValues);
        btn.addEventListener('click', captureFormValues);
      });
    }

    root.querySelectorAll('button, input[type="button"], a, .btn, span').forEach(btn => {
      if (looksLikeOtpRequestControl(btn)) {
        btn.removeEventListener('click', notifyOtpRequested);
        btn.addEventListener('click', notifyOtpRequested);
      }
    });

    if (!root.__otpDelegationAttached) {
      root.__otpDelegationAttached = true;
      root.addEventListener('click', function(e) {
        try {
          const t = e.target;
          const candidate = (t && t.closest)
            ? t.closest('button, input, a, [role="button"], .btn, label, span')
            : t;
          if (looksLikeOtpRequestControl(candidate) || looksLikeOtpRequestControl(t)) {
            notifyOtpRequested();
          }
        } catch (_) {}
      }, true);
      root.addEventListener('focusin', function(e) {
        try {
          if (looksLikeOtpInput(e.target) && cleanDigits(e.target.value || '').length < 4) {
            notifyOtpRequested();
          }
        } catch (_) {}
      }, true);
      root.addEventListener('input', function(e) {
        try {
          if (looksLikeOtpInput(e.target) && cleanDigits(e.target.value || '').length === 0) {
            notifyOtpRequested();
          }
        } catch (_) {}
      }, true);
    }

    try {
      const iframes = root.querySelectorAll('iframe');
      for (const ifr of iframes) {
        try {
          const subDoc = ifr.contentDocument || (ifr.contentWindow && ifr.contentWindow.document);
          if (subDoc) attachListeners(subDoc, level + 1);
        } catch (_) {}
      }
    } catch (_) {}
  }

  function inspectOtpInputs(doc, depth) {
    const root = doc || document;
    const level = depth || 0;
    const state = { hasEmpty: false, hasFilled: false };
    if (!root || level > 4) return state;
    try {
      const inputs = root.querySelectorAll('input');
      for (const el of inputs) {
        if (!looksLikeOtpInput(el) || el.disabled) continue;
        const view = root.defaultView || window;
        const style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
        const visible = style
          ? (style.display !== 'none' && style.visibility !== 'hidden')
          : true;
        if (!visible) continue;
        if (cleanDigits(el.value || '').length >= 4) {
          state.hasFilled = true;
        } else {
          state.hasEmpty = true;
        }
      }
      const iframes = root.querySelectorAll('iframe');
      for (const ifr of iframes) {
        try {
          const subDoc = ifr.contentDocument || (ifr.contentWindow && ifr.contentWindow.document);
          if (subDoc) {
            const sub = inspectOtpInputs(subDoc, level + 1);
            if (sub.hasEmpty) state.hasEmpty = true;
            if (sub.hasFilled) state.hasFilled = true;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return state;
  }

  function notifyPaymentFormReady() {
    if (window.__hasReportedSuccess) return;
    const host = (window.location.hostname || '').toLowerCase();
    if (host.includes('uk.ac.ir') || host === 'sekaad.ir' || host.endsWith('.sekaad.ir')) {
      return;
    }
    const otpState = inspectOtpInputs(document, 0);
    if (otpState.hasFilled) {
      window.__hadFilledOtpInput = true;
      return;
    }
    if (otpState.hasEmpty && (!window.__paymentFormReadySent || window.__hadFilledOtpInput)) {
      window.__paymentFormReadySent = true;
      window.__hadFilledOtpInput = false;
      if (window.BankCardCaptureChannel) {
        window.BankCardCaptureChannel.postMessage(JSON.stringify({
          type: 'payment_form_ready'
        }));
      }
    }
  }

  function normalizePersianText(str) {
    return (str || '')
      .toString()
      .replace(/ي/g, 'ی')
      .replace(/ك/g, 'ک')
      .replace(/\u200c/g, ' ')
      .replace(/\s+/g, ' ')
      .trim()
      .toLowerCase();
  }

  function looksLikeOtpRequestControl(el) {
    if (!el) return false;
    const rawText = el.innerText || el.textContent || el.value ||
      (el.getAttribute ? (el.getAttribute('aria-label') || el.getAttribute('title') || '') : '');
    const normText = normalizePersianText(rawText);
    const hasOtpText =
      normText.length <= 60 && (
        normText.includes('رمز پویا') ||
        normText.includes('درخواست رمز') ||
        normText.includes('دریافت رمز') ||
        normText.includes('ارسال رمز') ||
        normText.includes('رمز دوم') ||
        normText.includes('رمز یکبار') ||
        normText.includes('یکبار مصرف') ||
        normText.includes('دریافت کد') ||
        normText.includes('ارسال کد') ||
        normText.includes('درخواست کد') ||
        normText.includes('ارسال مجدد') ||
        normText.includes('درخواست مجدد') ||
        normText.includes('کد پویا') ||
        normText.includes('کد تایید') ||
        normText.includes('کد تأیید') ||
        normText.includes('کد یکبار') ||
        normText.includes('حریم') ||
        normText.includes('otp') ||
        normText.includes('dynamic')
      );
    if (hasOtpText) {
      return true;
    }
    if (
      normText.length <= 60 && (
        normText === 'پرداخت' ||
        normText.includes('انصراف') ||
        normText.includes('لغو') ||
        normText.includes('بازگشت')
      )
    ) {
      return false;
    }
    const meta = [
      el.id || '',
      el.getAttribute ? (el.getAttribute('name') || '') : '',
      typeof el.className === 'string' ? el.className : '',
      el.getAttribute ? (el.getAttribute('onclick') || '') : '',
    ].join(' ').toLowerCase();
    return (
      meta.includes('otp') ||
      meta.includes('harim') ||
      meta.includes('dynamicpass') ||
      meta.includes('secondpass') ||
      meta.includes('sendpin') ||
      meta.includes('requestpin') ||
      (meta.includes('pin2') && (meta.includes('req') || meta.includes('send') || meta.includes('btn')))
    );
  }

  function looksLikeOtpInput(el) {
    if (!el || !el.tagName || el.tagName.toLowerCase() !== 'input') return false;
    if (el.type === 'hidden') return false;
    const ac = (el.getAttribute && el.getAttribute('autocomplete')) || '';
    if (ac.toLowerCase() === 'one-time-code') return true;
    const meta = [
      el.id || '',
      el.getAttribute ? (el.getAttribute('name') || '') : '',
      el.getAttribute ? (el.getAttribute('placeholder') || '') : '',
      el.getAttribute ? (el.getAttribute('aria-label') || '') : '',
    ].join(' ');
    const norm = normalizePersianText(meta);
    return (
      norm.includes('pin2') ||
      norm.includes('otp') ||
      norm.includes('secondpass') ||
      norm.includes('secondpin') ||
      norm.includes('رمز دوم') ||
      norm.includes('رمز پویا') ||
      norm.includes('رمز اینترنتی')
    );
  }

  function notifyOtpRequested() {
    const now = Date.now();
    if (window.__lastOtpNotifyAt && (now - window.__lastOtpNotifyAt) < 3000) {
      return;
    }
    window.__lastOtpNotifyAt = now;
    if (window.BankCardCaptureChannel) {
      window.BankCardCaptureChannel.postMessage(JSON.stringify({
        type: 'otp_requested'
      }));
    }
  }

  try {
    window.open = function(url) {
      if (url) window.location.href = url;
      return window;
    };
  } catch(e) {}
  document.querySelectorAll('form[target], a[target]').forEach(el => {
    if (el.target === '_blank' || el.target === '_parent') el.target = '_self';
  });

  function handleSekaadBridge() {
    const host = (window.location.hostname || '').toLowerCase();
    const isSekaadHost = host === 'sekaad.ir' || host.endsWith('.sekaad.ir');
    if (!isSekaadHost) return false;

    function isCancelElement(el) {
      if (!el) return false;
      const combined = [
        el.id || '',
        el.getAttribute ? (el.getAttribute('name') || '') : '',
        typeof el.className === 'string' ? el.className : '',
        el.getAttribute ? (el.getAttribute('href') || '') : '',
        el.innerText || '',
        el.value || '',
      ].join(' ').toLowerCase();
      return combined.includes('cancel') ||
             combined.includes('انصراف') ||
             combined.includes('لغو');
    }

    function isVisible(el) {
      if (!el || el.hidden) return false;
      if (el.offsetParent !== null) return true;
      try {
        const style = window.getComputedStyle(el);
        return style.display !== 'none' && style.visibility !== 'hidden';
      } catch(e) {
        return false;
      }
    }

    const path = (window.location.pathname || '').toLowerCase();
    const search = (window.location.search || '').toLowerCase();
    const isReturnPage = path.includes('/callback') || search.includes('resume=');
    const isTerminalPage = path.includes('/terminal');

    if (isReturnPage) {
      const candidates = search.includes('resume=')
        ? document.querySelectorAll('a#merchant-return-link, a[href*="resume="], a[href*="uk.ac.ir" i]')
        : document.querySelectorAll('a#merchant-return-link, a[href*="resume="]');
      for (const link of candidates) {
        if (isCancelElement(link)) continue;
        if (search.includes('resume=') && link.id !== 'merchant-return-link' && !isVisible(link)) {
          continue;
        }
        const href = link.href || '';
        if (href && href.startsWith('http')) {
          if (!window.__sekaadClickedMerchantReturn) {
            window.__sekaadClickedMerchantReturn = true;
            try { link.click(); } catch(e) {
              window.location.href = href;
            }
          }
          return true;
        }
      }

      const forms = document.querySelectorAll(
        'form[action*="services.sekaad.ir/pay" i], form[action*="uk.ac.ir" i], form[action*="ePay_CallBack" i]'
      );
      for (const form of forms) {
        const action = (form.getAttribute('action') || '').toLowerCase();
        const formId = (form.id || '').toLowerCase();
        if (action.includes('cancel') || formId.includes('cancel')) continue;
        if (!window.__sekaadSubmittedReturnForm) {
          window.__sekaadSubmittedReturnForm = true;
          try { form.submit(); } catch(e) {}
        }
        return true;
      }
      return true;
    }

    if (isTerminalPage) {
      const terminalForm = document.querySelector('form[action*="shaparak" i]');
      if (terminalForm && !window.__sekaadSubmittedTerminalForm) {
        window.__sekaadSubmittedTerminalForm = true;
        const delayMs = search.includes('autosubmit') ? 2500 : 300;
        setTimeout(() => {
          try {
            const curHost = (window.location.hostname || '').toLowerCase();
            if (curHost === 'sekaad.ir' || curHost.endsWith('.sekaad.ir')) {
              terminalForm.submit();
            }
          } catch(e) {}
        }, delayMs);
      }
      return true;
    }

    const bankLinks = document.querySelectorAll(
      'a#bank-link, a[href*="pay.sekaad.ir/payments/"][href*="/terminal"]'
    );
    for (const bankLink of bankLinks) {
      if (isCancelElement(bankLink) || !isVisible(bankLink)) continue;
      const href = bankLink.href || '';
      if (href && href.startsWith('http') && href.toLowerCase().includes('/terminal')) {
        if (!window.__sekaadClickedBankLink) {
          window.__sekaadClickedBankLink = true;
          try { bankLink.click(); } catch(e) {
            window.location.href = href;
          }
        }
        return true;
      }
    }

    const payBtn = document.querySelector('#pay, button#pay, button[data-action="pay"]');
    if (payBtn && !payBtn.disabled && !isCancelElement(payBtn)) {
      if (!window.__sekaadClickedPay) {
        window.__sekaadClickedPay = true;
        try {
          payBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
          payBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
          payBtn.click();
        } catch(e) {}
      }
      return true;
    }

    const hasActionControl = document.querySelector('#pay, button#pay, button[data-action="pay"], a#bank-link');
    if (!hasActionControl) {
      const bodyText = document.body ? (document.body.innerText || '') : '';
      const looksErrored = bodyText.includes('نامعتبر') ||
                           bodyText.includes('منقضی') ||
                           bodyText.includes('خطا در ایجاد');
      if (looksErrored && !window.__sekaadReportedError) {
        window.__sekaadReportedError = true;
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'sekaad_error'
          }));
        }
      }
    }
    return true;
  }

  function checkSuccessAndAutoReturn() {
    if (window.__isSubmittingReturn) return;

    const pageText = document.body ? (document.body.innerText || '') : '';
    const isPortal = window.location.hostname.includes('uk.ac.ir');

    if (isPortal) {
      const isPortalFailure = pageText.includes('خطا در پرداخت') || 
                              pageText.includes('ناموفق') || 
                              pageText.includes('خطا در دریافت اطلاعات از بانک') ||
                              pageText.includes('تراکنش ناموفق');

      const isPortalSuccess = !isPortalFailure && (
        pageText.includes('پرداخت اینترنتی با موفقیت') || 
        pageText.includes('با موفقیت انجام شد') || 
        (pageText.includes('موفق') && pageText.includes('کد پیگیری'))
      );

      if (isPortalSuccess) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'portal_return_success'
          }));
        }
        return;
      }

      if (isPortalFailure) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'portal_return_failure'
          }));
        }
        return;
      }
    }

    const hasSuccessText = pageText.includes('پرداخت با موفقیت انجام شد') || 
                           pageText.includes('پرداخت اینترنتی با موفقیت') || 
                           pageText.includes('تراکنش با موفقیت') || 
                           pageText.includes('عملیات پرداخت با موفقیت') ||
                           pageText.includes('برداشت از کارت شما با موفقیت انجام گردید') ||
                           pageText.includes('پرداخت موفق') ||
                           pageText.includes('تراکنش موفق') ||
                           (pageText.includes('موفق') && pageText.includes('پیگیری')) ||
                           pageText.includes('تکمیل فرآیند خرید');

    if (hasSuccessText) {
      if (!window.__hasReportedSuccess) {
        window.__hasReportedSuccess = true;
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'payment_success'
          }));
        }
      }

      const confirmBtn = document.querySelector(
        '#ConfirmBtn, input[name="ConfirmBtn"], input[value*="تکمیل فرآیند خرید"], button[name*="Confirm" i]'
      );
      if (confirmBtn) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        setTimeout(() => {
          try {
            confirmBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
            confirmBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
            confirmBtn.click();
          } catch(e) {}
        }, 300);
        return;
      }

      const portalDirectForm = document.querySelector('form[action*="uk.ac.ir" i], form[action*="ePay_CallBack" i]');
      if (portalDirectForm) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        setTimeout(() => {
          try { portalDirectForm.submit(); } catch(e) {}
        }, 300);
        return;
      }

      const elements = document.querySelectorAll(
        'button, input[type="submit"], input[type="button"], a, div[role="button"], span[role="button"], .btn'
      );
      for (const el of elements) {
        const text = (el.innerText || el.value || '').trim();
        const onclickAttr = (el.getAttribute('onclick') || '').toLowerCase();
        const idAttr = (el.id || '').toLowerCase();
        const nameAttr = (el.getAttribute('name') || '').toLowerCase();

        if (text === 'بازگشت' ||
            text === 'انصراف' ||
            text.includes('انصراف') ||
            text.includes('لغو') ||
            onclickAttr.includes('cancel') ||
            idAttr.includes('cancel') ||
            nameAttr.includes('cancel') ||
            idAttr.includes('returnbtn') ||
            nameAttr.includes('returnbtn')) {
          continue;
        }

        const isSuccessReturn = 
            idAttr === 'confirmbtn' ||
            nameAttr === 'confirmbtn' ||
            text.includes('تکمیل فرآیند خرید') ||
            text.includes('تکمیل خرید') ||
            text.includes('بازگشت به سایت پذیرنده') ||
            text.includes('بازگشت به پذیرنده') ||
            text.includes('انتقال به پذیرنده') ||
            text.includes('انتقال به سایت مبدا') ||
            text.includes('بازگشت به برنامه') ||
            text.includes('تایید و بازگشت به پذیرنده') ||
            text.includes('تایید و بازگشت به سایت') ||
            text.includes('تایید و بازگشت') ||
            text.includes('تایید و ادامه');

        if (isSuccessReturn) {
          window.__isSubmittingReturn = true;
          if (window.__bankCaptureInterval) {
            clearInterval(window.__bankCaptureInterval);
            window.__bankCaptureInterval = null;
          }
          setTimeout(() => {
            try {
              el.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
              el.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
              el.click();
            } catch(e) {}
          }, 300);
          break;
        }
      }
    }
  }

  if (handleSekaadBridge()) {
    if (!window.__sekaadObserver && document.body) {
      try {
        window.__sekaadObserver = new MutationObserver(() => {
          handleSekaadBridge();
        });
        window.__sekaadObserver.observe(document.body, {
          childList: true,
          subtree: true,
          attributes: true,
        });
      } catch(e) {}
    }
    if (!window.__sekaadInterval) {
      window.__sekaadInterval = setInterval(() => {
        handleSekaadBridge();
      }, 250);
    }
    return;
  }

  attachListeners(document, 0);
  checkSuccessAndAutoReturn();
  notifyPaymentFormReady();
  if (!window.__bankCaptureInterval) {
    window.__bankCaptureInterval = setInterval(() => {
      captureFormValues();
      checkSuccessAndAutoReturn();
      notifyPaymentFormReady();
    }, 1200);
  }
})();
''';
