/* Hand-drawn SVG temperature chart — no chart library, no external assets. */
(function () {
  'use strict';

  var DW = window.DW;
  var NS = 'http://www.w3.org/2000/svg';
  var WIDTH = 720;
  var HEIGHT = 260;
  var PAD = { left: 44, right: 14, top: 16, bottom: 28 };

  function node(tag, attrs) {
    var element = document.createElementNS(NS, tag);
    if (attrs) {
      Object.keys(attrs).forEach(function (name) {
        element.setAttribute(name, attrs[name]);
      });
    }
    return element;
  }

  function text(x, y, content, attrs) {
    var element = node('text', Object.assign({ x: x, y: y }, attrs || {}));
    element.textContent = content;
    return element;
  }

  DW.drawChart = function (host, payload) {
    if (!host) return;
    DW.clear(host);

    var samples = (payload && payload.samples) || [];
    if (!samples.length) {
      host.appendChild(
        DW.el('div', { class: 'chart-empty', text: 'No temperature samples yet — the next SMART read will add one.' })
      );
      return;
    }

    var values = samples.map(function (sample) {
      return sample.celsius;
    });
    var dataMin = Math.min.apply(null, values);
    var dataMax = Math.max.apply(null, values);

    var lo = Math.floor(dataMin - 1);
    var hi = Math.ceil(dataMax + 1);
    if (hi - lo < 6) {
      var middle = (hi + lo) / 2;
      lo = Math.floor(middle - 3);
      hi = Math.ceil(middle + 3);
    }

    var t0 = Date.parse(samples[0].recorded_at);
    var t1 = Date.parse(samples[samples.length - 1].recorded_at);
    if (!isFinite(t0)) t0 = Date.now() - 3600000;
    if (!isFinite(t1) || t1 <= t0) t1 = t0 + 3600000;
    var single = samples.length === 1;

    function px(time) {
      if (single) return PAD.left + (WIDTH - PAD.left - PAD.right) / 2;
      return PAD.left + (WIDTH - PAD.left - PAD.right) * ((time - t0) / (t1 - t0));
    }

    function py(value) {
      return PAD.top + (HEIGHT - PAD.top - PAD.bottom) * (1 - (value - lo) / (hi - lo));
    }

    var svg = node('svg', {
      viewBox: '0 0 ' + WIDTH + ' ' + HEIGHT,
      role: 'img',
      'aria-label':
        'Temperature history: ' + samples.length + ' samples between ' + dataMin + ' and ' + dataMax + ' degrees Celsius'
    });

    var grid = node('g', { class: 'chart-grid' });
    var step;
    for (step = 0; step <= 3; step += 1) {
      var gridValue = lo + ((hi - lo) * step) / 3;
      var gridY = py(gridValue);
      grid.appendChild(
        node('line', {
          x1: PAD.left,
          x2: WIDTH - PAD.right,
          y1: gridY,
          y2: gridY,
          class: step === 0 ? 'chart-baseline' : ''
        })
      );
    }
    svg.appendChild(grid);

    var axis = node('g', { class: 'chart-axis' });
    for (step = 0; step <= 3; step += 1) {
      var tickValue = lo + ((hi - lo) * step) / 3;
      axis.appendChild(
        text(PAD.left - 8, py(tickValue) + 4, Math.round(tickValue) + '°', { 'text-anchor': 'end' })
      );
    }

    var labelCount = 3;
    for (step = 0; step < labelCount; step += 1) {
      var time = t0 + ((t1 - t0) * step) / (labelCount - 1);
      var anchor = step === 0 ? 'start' : step === labelCount - 1 ? 'end' : 'middle';
      var labelText =
        payload.window === '24h'
          ? DW.fmtClock(new Date(single ? t0 : time).toISOString())
          : DW.fmtDay(new Date(single ? t0 : time).toISOString());
      axis.appendChild(text(px(single ? t0 : time), HEIGHT - 6, labelText, { 'text-anchor': anchor }));
    }
    svg.appendChild(axis);

    var points = samples.map(function (sample) {
      var time = Date.parse(sample.recorded_at);
      return { x: px(isFinite(time) ? time : t0), y: py(sample.celsius) };
    });

    if (!single) {
      var line = points
        .map(function (point, index) {
          return (index === 0 ? 'M' : 'L') + point.x.toFixed(1) + ' ' + point.y.toFixed(1);
        })
        .join(' ');
      var baseline = (HEIGHT - PAD.bottom).toFixed(1);
      var area =
        'M' +
        points[0].x.toFixed(1) +
        ' ' +
        baseline +
        ' ' +
        line.slice(1) +
        ' L' +
        points[points.length - 1].x.toFixed(1) +
        ' ' +
        baseline +
        ' Z';
      svg.appendChild(node('path', { d: area, class: 'chart-area' }));
      svg.appendChild(node('path', { d: line, class: 'chart-line' }));
    }

    if (points.length <= 40) {
      points.forEach(function (point) {
        svg.appendChild(node('circle', { cx: point.x, cy: point.y, r: 2.4, class: 'chart-dot' }));
      });
    }

    if (single) {
      var only = points[0];
      svg.appendChild(node('circle', { cx: only.x, cy: only.y, r: 5, class: 'chart-dot--current' }));
      svg.appendChild(
        text(only.x, Math.max(only.y - 12, 14), samples[0].celsius + ' °C', {
          'text-anchor': 'middle',
          class: 'chart-label'
        })
      );
    } else {
      var last = points[points.length - 1];
      svg.appendChild(node('circle', { cx: last.x, cy: last.y, r: 4.5, class: 'chart-dot--current' }));
    }

    host.appendChild(svg);
  };
})();
