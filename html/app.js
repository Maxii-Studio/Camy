// Camy - NUI logic
// Comunicazione con il client Lua tramite messaggi NUI e callback fetch.
(function () {
    'use strict';

    var resourceName = window.GetParentResourceName ? window.GetParentResourceName() : 'Camy';

    function post(callback, data) {
        return fetch('https://' + resourceName + '/' + callback, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(data || {}),
        }).catch(function () { /* NUI non disponibile in anteprima browser */ });
    }

    function $(id) { return document.getElementById(id); }

    var panel = $('panel');
    var gallery = $('gallery');
    var lightbox = $('lightbox');
    var flash = $('flash');

    var state = {
        mode: 'freecam',
        letterbox: false,
        crosshair: false,
        playing: false,
    };

    // ------------------------------------------------------------------
    // Rendering stato
    // ------------------------------------------------------------------
    function renderState(s) {
        if (!s) return;
        state.mode = s.mode || state.mode;
        state.playing = !!s.playing;

        document.querySelectorAll('#modes .mode').forEach(function (btn) {
            btn.classList.toggle('active', btn.dataset.mode === state.mode);
        });

        if (s.coords) {
            $('coords').textContent =
                'X ' + s.coords.x.toFixed(1) +
                ' · Y ' + s.coords.y.toFixed(1) +
                ' · Z ' + s.coords.z.toFixed(1);
        }
        if (typeof s.speed === 'number') {
            $('in-speed').value = s.speed;
            $('out-speed').textContent = s.speed.toFixed(1);
        }
        if (typeof s.fov === 'number') {
            $('in-fov').value = s.fov;
            $('out-fov').textContent = Math.round(s.fov);
        }
        if (typeof s.smoothing === 'number') {
            $('in-smoothing').value = s.smoothing;
            $('out-smoothing').textContent = s.smoothing.toFixed(2);
        }
        if (typeof s.segmentTime === 'number') {
            $('in-segment').value = s.segmentTime;
            $('out-segment').textContent = s.segmentTime.toFixed(1);
        }
        if (typeof s.playSpeed === 'number') {
            $('in-playspeed').value = s.playSpeed;
            $('out-playspeed').textContent = s.playSpeed.toFixed(1) + 'x';
        }
        if (typeof s.keyframes === 'number') {
            $('keyframe-count').textContent = s.keyframes;
        }
        $('in-loop').checked = !!s.loop;
        setLetterbox(!!s.letterbox);
        setCrosshair(!!s.crosshair);
        $('in-letterbox').checked = !!s.letterbox;
        $('in-crosshair').checked = !!s.crosshair;
        $('btn-play').textContent = state.playing ? '▶ In riproduzione' : '▶ Play';

        if (Array.isArray(s.presets)) renderPresets(s.presets);
    }

    function setLetterbox(on) {
        state.letterbox = on;
        $('letterbox-top').classList.toggle('hidden', !on);
        $('letterbox-bottom').classList.toggle('hidden', !on);
    }

    function setCrosshair(on) {
        state.crosshair = on;
        $('crosshair').classList.toggle('hidden', !on);
    }

    function renderPresets(names) {
        var list = $('preset-list');
        list.innerHTML = '';
        names.forEach(function (name) {
            var chip = document.createElement('span');
            chip.className = 'chip';
            chip.title = 'Vai al preset ' + name;
            var label = document.createElement('span');
            label.textContent = name;
            chip.appendChild(label);
            var del = document.createElement('button');
            del.textContent = '✕';
            del.title = 'Elimina preset';
            del.addEventListener('click', function (ev) {
                ev.stopPropagation();
                post('deletePreset', { name: name });
            });
            chip.appendChild(del);
            chip.addEventListener('click', function () {
                post('loadPreset', { name: name });
            });
            list.appendChild(chip);
        });
    }

    // ------------------------------------------------------------------
    // Galleria
    // ------------------------------------------------------------------
    function escapeHtml(text) {
        var div = document.createElement('div');
        div.textContent = text == null ? '' : String(text);
        return div.innerHTML;
    }

    function renderGallery(photos, isAdmin) {
        gallery.classList.remove('hidden');
        $('gallery-subtitle').textContent = isAdmin
            ? 'Modalita admin: tutte le foto (' + photos.length + ')'
            : 'Le tue foto (' + photos.length + ')';
        var grid = $('gallery-grid');
        grid.innerHTML = '';
        $('gallery-empty').classList.toggle('hidden', photos.length > 0);

        photos.forEach(function (photo) {
            var card = document.createElement('article');
            card.className = 'photo-card';
            card.dataset.id = photo.id;

            var img = document.createElement('img');
            img.src = photo.imageUrl;
            img.alt = 'Foto di ' + (photo.playerName || 'giocatore');
            img.loading = 'lazy';
            img.addEventListener('click', function () {
                $('lightbox-img').src = photo.imageUrl;
                $('lightbox-caption').textContent =
                    (photo.street || '') + ' · ' + (photo.mode || '') +
                    ' · FOV ' + Math.round(photo.fov || 50) +
                    (photo.playerName ? ' · ' + photo.playerName : '');
                lightbox.classList.remove('hidden');
            });
            card.appendChild(img);

            var meta = document.createElement('div');
            meta.className = 'photo-meta';
            meta.innerHTML =
                '<strong>' + escapeHtml(photo.street || 'Posizione sconosciuta') + '</strong>' +
                escapeHtml(photo.mode || '') + ' · FOV ' + Math.round(photo.fov || 50) + '<br>' +
                escapeHtml(photo.coords || '') + '<br>' +
                escapeHtml(photo.createdAt || '') +
                (isAdmin && photo.playerName ? '<br>di ' + escapeHtml(photo.playerName) : '');
            var del = document.createElement('button');
            del.className = 'del';
            del.textContent = 'Elimina';
            del.addEventListener('click', function () {
                post('deletePhoto', { id: photo.id });
            });
            meta.appendChild(document.createElement('br'));
            meta.appendChild(del);
            card.appendChild(meta);
            grid.appendChild(card);
        });
    }

    // ------------------------------------------------------------------
    // Messaggi dal client Lua
    // ------------------------------------------------------------------
    window.addEventListener('message', function (event) {
        var data = event.data || {};
        switch (data.action) {
            case 'open':
                panel.classList.remove('hidden');
                break;
            case 'close':
                panel.classList.add('hidden');
                gallery.classList.add('hidden');
                lightbox.classList.add('hidden');
                setLetterbox(false);
                setCrosshair(false);
                break;
            case 'state':
                renderState(data);
                break;
            case 'flash':
                flash.classList.remove('hidden', 'go');
                // Riavvia l'animazione
                void flash.offsetWidth;
                flash.classList.add('go');
                setTimeout(function () { flash.classList.add('hidden'); }, 500);
                break;
            case 'hideForPhoto':
                panel.classList.add('hidden');
                gallery.classList.add('hidden');
                break;
            case 'showAfterPhoto':
                panel.classList.remove('hidden');
                break;
            case 'gallery':
                renderGallery(data.photos || [], !!data.isAdmin);
                break;
            case 'galleryClose':
                gallery.classList.add('hidden');
                lightbox.classList.add('hidden');
                break;
            case 'galleryDeleted': {
                var card = document.querySelector('.photo-card[data-id="' + data.id + '"]');
                if (card) card.remove();
                break;
            }
        }
    });

    // ------------------------------------------------------------------
    // Controlli pannello
    // ------------------------------------------------------------------
    document.querySelectorAll('#modes .mode').forEach(function (btn) {
        btn.addEventListener('click', function () {
            post('setMode', { mode: btn.dataset.mode });
        });
    });

    function bindSlider(inputId, outputId, key, format) {
        var input = $(inputId);
        input.addEventListener('input', function () {
            var value = parseFloat(input.value);
            $(outputId).textContent = format(value);
            post('setSetting', { key: key, value: value });
        });
    }
    bindSlider('in-speed', 'out-speed', 'speed', function (v) { return v.toFixed(1); });
    bindSlider('in-fov', 'out-fov', 'fov', function (v) { return Math.round(v); });
    bindSlider('in-smoothing', 'out-smoothing', 'smoothing', function (v) { return v.toFixed(2); });
    bindSlider('in-segment', 'out-segment', 'segmentTime', function (v) { return v.toFixed(1); });
    bindSlider('in-playspeed', 'out-playspeed', 'playSpeed', function (v) { return v.toFixed(1) + 'x'; });

    function bindToggle(inputId, key, apply) {
        $(inputId).addEventListener('change', function (ev) {
            if (apply) apply(ev.target.checked);
            post('setSetting', { key: key, value: ev.target.checked });
        });
    }
    bindToggle('in-letterbox', 'letterbox', setLetterbox);
    bindToggle('in-crosshair', 'crosshair', setCrosshair);
    bindToggle('in-collision', 'collision', null);
    bindToggle('in-loop', 'loop', null);

    $('btn-close').addEventListener('click', function () { post('close'); });
    $('btn-hide').addEventListener('click', function () {
        panel.classList.add('hidden');
        post('hidePanel');
    });
    $('btn-add-keyframe').addEventListener('click', function () { post('addKeyframe'); });
    $('btn-play').addEventListener('click', function () { post('playPath'); });
    $('btn-pause').addEventListener('click', function () { post('pausePath'); });
    $('btn-stop').addEventListener('click', function () { post('stopPath'); });
    $('btn-clear-keyframes').addEventListener('click', function () { post('clearKeyframes'); });
    $('btn-photo').addEventListener('click', function () { post('takePhoto'); });
    $('btn-gallery').addEventListener('click', function () { post('openGallery'); });
    $('btn-gallery-close').addEventListener('click', function () {
        gallery.classList.add('hidden');
        post('closeGallery');
    });
    $('btn-save-preset').addEventListener('click', function () {
        var name = $('preset-name').value.trim();
        if (!name) return;
        post('savePreset', { name: name });
        $('preset-name').value = '';
    });
    $('preset-name').addEventListener('keydown', function (ev) {
        if (ev.key === 'Enter') $('btn-save-preset').click();
        ev.stopPropagation();
    });

    lightbox.addEventListener('click', function () {
        lightbox.classList.add('hidden');
    });

    document.addEventListener('keydown', function (ev) {
        if (ev.key === 'Escape') {
            if (!lightbox.classList.contains('hidden')) {
                lightbox.classList.add('hidden');
            } else if (!gallery.classList.contains('hidden')) {
                gallery.classList.add('hidden');
                post('closeGallery');
            } else if (!panel.classList.contains('hidden')) {
                post('close');
            }
        }
    });
})();
