/* ==========================================================================
   Relocation — site behaviour
   ========================================================================== */
(function () {
  'use strict';

  /* ---------------------------------------------------------- mobile nav */
  var navToggle = document.getElementById('nav-toggle');
  var siteNav = document.getElementById('site-nav');

  function closeNav() {
    if (!siteNav) return;
    siteNav.classList.remove('is-open');
    if (navToggle) navToggle.setAttribute('aria-expanded', 'false');
  }

  if (navToggle && siteNav) {
    navToggle.addEventListener('click', function () {
      var open = siteNav.classList.toggle('is-open');
      navToggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    });

    siteNav.addEventListener('click', function (event) {
      if (event.target.closest('a')) closeNav();
    });

    document.addEventListener('click', function (event) {
      if (!siteNav.classList.contains('is-open')) return;
      if (siteNav.contains(event.target) || navToggle.contains(event.target)) return;
      closeNav();
    });

    document.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') closeNav();
    });
  }

  /* ------------------------------------------- sticky header + progress */
  var header = document.getElementById('site-header') || document.querySelector('.site-header');
  var toTop = document.getElementById('to-top');
  var progressBar = document.getElementById('progress-bar');

  function onScroll() {
    var y = window.scrollY || window.pageYOffset || 0;
    if (header) header.classList.toggle('is-stuck', y > 8);
    if (toTop) toTop.hidden = y < 600;
    if (progressBar) {
      var max = document.documentElement.scrollHeight - window.innerHeight;
      var pct = max > 0 ? (y / max) * 100 : 0;
      progressBar.style.width = (pct < 0 ? 0 : pct > 100 ? 100 : pct) + '%';
    }
  }

  window.addEventListener('scroll', onScroll, { passive: true });
  window.addEventListener('resize', onScroll);
  onScroll();

  if (toTop) {
    toTop.addEventListener('click', function () {
      window.scrollTo({ top: 0, behavior: 'smooth' });
    });
  }

  /* ---------------------------------------------------------- tabs */
  document.querySelectorAll('[data-tabs]').forEach(function (group) {
    var tabs = Array.prototype.slice.call(group.querySelectorAll('.tab'));
    if (!tabs.length) return;

    var autoDelay = parseInt(group.getAttribute('data-autoplay'), 10);
    var timer = null;
    var paused = false;

    function select(tab, manual) {
      tabs.forEach(function (candidate) {
        var panel = document.getElementById(candidate.getAttribute('aria-controls'));
        var active = candidate === tab;
        candidate.classList.toggle('is-active', active);
        candidate.setAttribute('aria-selected', active ? 'true' : 'false');
        candidate.setAttribute('tabindex', active ? '0' : '-1');
        if (panel) {
          panel.classList.toggle('is-active', active);
          panel.hidden = !active;
        }
      });

      if (!autoDelay) return;
      schedule();
    }

    function nextTab() {
      var current = tabs.filter(function (tab) {
        return tab.classList.contains('is-active');
      })[0];
      return tabs[(tabs.indexOf(current) + 1) % tabs.length];
    }

    function stop() {
      if (timer) { clearTimeout(timer); timer = null; }
    }

    function schedule() {
      stop();
      if (!autoDelay || paused || document.hidden) return;
      timer = setTimeout(function () {
        select(nextTab(), false);
      }, autoDelay);
    }

    function setPaused(value) {
      paused = value;
      group.classList.toggle('is-paused', value);
      if (value) {
        stop();
      } else {
        schedule();
      }
    }

    tabs.forEach(function (tab, index) {
      tab.addEventListener('click', function () { select(tab, true); });

      tab.addEventListener('keydown', function (event) {
        var next = null;
        if (event.key === 'ArrowRight') next = tabs[(index + 1) % tabs.length];
        if (event.key === 'ArrowLeft') next = tabs[(index - 1 + tabs.length) % tabs.length];
        if (event.key === 'Home') next = tabs[0];
        if (event.key === 'End') next = tabs[tabs.length - 1];
        if (!next) return;
        event.preventDefault();
        next.focus();
        select(next, true);
      });
    });

    if (autoDelay) {
      group.addEventListener('mouseenter', function () { setPaused(true); });
      group.addEventListener('mouseleave', function () { setPaused(false); });
      group.addEventListener('focusin', function () { setPaused(true); });
      group.addEventListener('focusout', function (event) {
        if (group.contains(event.relatedTarget)) return;
        setPaused(false);
      });
      document.addEventListener('visibilitychange', function () {
        if (document.hidden) {
          stop();
        } else if (!paused) {
          schedule();
        }
      });
    }

    select(tabs[0], true);
  });

  /* ---------------------------------------------------------- accordion */
  document.querySelectorAll('[data-accordion]').forEach(function (accordion) {
    var items = Array.prototype.slice.call(accordion.querySelectorAll('details'));
    items.forEach(function (item) {
      item.addEventListener('toggle', function () {
        if (!item.open) return;
        items.forEach(function (other) {
          if (other !== item) other.open = false;
        });
      });
    });
  });

  /* ---------------------------------------------------------- youtube facade */
  document.querySelectorAll('.video-shell').forEach(function (shell) {
    var facade = shell.querySelector('.video-facade');
    var button = shell.querySelector('.video-play');
    if (!facade || !button) return;

    function play() {
      var id = shell.getAttribute('data-video-id');
      if (!id) return;
      var title = shell.getAttribute('data-video-title') || 'Video player';
      var iframe = document.createElement('iframe');
      iframe.src =
        'https://www.youtube-nocookie.com/embed/' +
        id +
        '?autoplay=1&rel=0&modestbranding=1&playsinline=1';
      iframe.title = title;
      iframe.allow =
        'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share';
      iframe.setAttribute('allowfullscreen', '');
      shell.innerHTML = '';
      shell.appendChild(iframe);
    }

    button.addEventListener('click', play);
    facade.addEventListener('click', function (event) {
      if (event.target === button) return;
      play();
    });
  });

  /* ---------------------------------------------------------- reveal on scroll */
  var revealables = document.querySelectorAll('.reveal');
  if (revealables.length) {
    if ('IntersectionObserver' in window) {
      var observer = new IntersectionObserver(
        function (entries) {
          entries.forEach(function (entry) {
            if (!entry.isIntersecting) return;
            entry.target.classList.add('is-visible');
            observer.unobserve(entry.target);
          });
        },
        { threshold: 0.12, rootMargin: '0px 0px -8% 0px' }
      );
      revealables.forEach(function (element, index) {
        element.style.transitionDelay = Math.min(index % 6, 5) * 60 + 'ms';
        observer.observe(element);
      });
    } else {
      revealables.forEach(function (element) { element.classList.add('is-visible'); });
    }
  }

  /* ---------------------------------------------------------- active nav link */
  var navLinks = Array.prototype.slice.call(document.querySelectorAll('.site-nav a[href^="#"]'));
  var sections = navLinks
    .map(function (link) {
      var id = link.getAttribute('href').slice(1);
      var section = id ? document.getElementById(id) : null;
      return section ? { link: link, section: section } : null;
    })
    .filter(Boolean);

  if (sections.length && 'IntersectionObserver' in window) {
    var spy = new IntersectionObserver(
      function (entries) {
        entries.forEach(function (entry) {
          if (!entry.isIntersecting) return;
          navLinks.forEach(function (link) { link.classList.remove('is-active'); });
          var match = sections.find(function (pair) {
            return pair.section === entry.target;
          });
          if (match) match.link.classList.add('is-active');
        });
      },
      { rootMargin: '-45% 0px -50% 0px', threshold: 0 }
    );
    sections.forEach(function (entry) { spy.observe(entry.section); });
  }

  /* ---------------------------------------------------------- footer year */
  var year = document.getElementById('year');
  if (year) year.textContent = String(new Date().getFullYear());

  /* ------------------------------------------------ live clock + signal */
  var clockNodes = document.querySelectorAll('.mock-time');

  function pad2(value) { return value < 10 ? '0' + value : String(value); }

  function renderClock() {
    var now = new Date();
    var text = now.getHours() + ':' + pad2(now.getMinutes()) + ':' + pad2(now.getSeconds());
    clockNodes.forEach(function (node) { node.textContent = text; });
  }

  if (clockNodes.length) {
    renderClock();
    window.setInterval(renderClock, 1000);
  }

  var signalNodes = document.querySelectorAll('.mock-signal');
  var connection = navigator.connection || navigator.mozConnection || navigator.webkitConnection;

  function signalLevel() {
    if (navigator.onLine === false) return 0;
    if (!connection) return 3;
    if (connection.saveData) return 1;
    switch (connection.effectiveType) {
      case 'slow-2g':
      case '2g':
        return 1;
      case '3g':
        return 2;
      case '4g':
        return typeof connection.downlink === 'number' && connection.downlink >= 10 ? 4 : 3;
      default:
        return 3;
    }
  }

  function renderSignal() {
    var level = signalLevel();
    var labels = [
      'Offline',
      'Weak connection',
      'Fair connection',
      'Good connection',
      'Excellent connection'
    ];
    signalNodes.forEach(function (node) {
      for (var i = 0; i <= 4; i += 1) node.classList.remove('lv-' + i);
      node.classList.add('lv-' + level);
      node.setAttribute('aria-label', labels[level]);
      node.setAttribute('title', labels[level]);
    });
  }

  if (signalNodes.length) {
    renderSignal();
    window.addEventListener('online', renderSignal);
    window.addEventListener('offline', renderSignal);
    if (connection && connection.addEventListener) {
      connection.addEventListener('change', renderSignal);
    }
  }
})();
