// Camy - NUI logic (v1.1.0)
// Comunicazione con il client Lua tramite messaggi NUI e callback fetch.
//
// Messaggi in ingresso (compatibili con la 1.0.0, che usa `action`, e con
// la 1.1.0, che usa `type` per le novita: qui accettiamo entrambi):
//   { action = 'open' | 'close' | 'state' | 'flash' | 'hideForPhoto' |
//              'showAfterPhoto' | 'gallery' | 'galleryClose' | 'galleryDeleted' }
//   { type = 'violation', data = { speed, limit, excess, plate, street, message } }
//   { type = 'speedcams', cameras = [...] }
//   { type = 'violations', items = [...] }
//   { type = 'locale', locale = 'it' }
//
// Callback in uscita: quelle storiche (close, setMode, setSetting, keyframe,
// loadPreset, takePhoto, openGallery, closeGallery, deletePhoto, ...) piu
// presetCreate / presetRename / presetDelete, setLocale, closeViolation.
// Per crea/elimina preset, se il client Lua non registra ancora i nuovi nomi
// (404), si ripiega sui vecchi savePreset / deletePreset della 1.0.0.
(function () {
    'use strict';

    var resourceName = window.GetParentResourceName ? window.GetParentResourceName() : 'Camy';

    function post(callback, data) {
        return fetch('https://' + resourceName + '/' + callback, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(data || {}),
        }).catch(function () { return null; /* NUI non disponibile in anteprima browser */ });
    }

    // Nuovo nome callback con ripiego sul nome 1.0.0 se il Lua non lo espone.
    function postWithFallback(callback, legacyCallback, data) {
        return post(callback, data).then(function (res) {
            if (res && !res.ok && legacyCallback) return post(legacyCallback, data);
            return res;
        });
    }

    function $(id) { return document.getElementById(id); }

    var panel = $('panel');
    var gallery = $('gallery');
    var lightbox = $('lightbox');
    var flash = $('flash');
    var toast = $('violation-toast');

    // ------------------------------------------------------------------
    // Lingue
    // Le stringhe del pannello vivono qui: il Lua manda solo il codice
    // lingua ({ type = 'locale', locale = 'fr' }) o lo riceve dal
    // selettore tramite la callback setLocale. Se una chiave manca in una
    // lingua si ripiega sull'italiano, mai su una chiave grezza a schermo.
    // ------------------------------------------------------------------
    var LOCALES = ['it', 'en', 'fr', 'es', 'pt', 'de'];

    var I18N = {
        it: {
            language: 'Lingua', speed: 'Velocita', letterbox: 'Letterbox',
            crosshair: 'Mirino', collision: 'Collisione', loop: 'Loop path',
            cinematicPath: 'Path cinematico',
            keyframesHint: 'keyframe · tasto K per aggiungerne uno',
            addKeyframe: '+ Keyframe', play: '▶ Play', playing: '▶ In riproduzione',
            pause: '⏸ Pausa', clear: 'Pulisci',
            segmentTime: 'Durata segmento (s)', playSpeed: 'Velocita riproduzione',
            presets: 'Preset posizioni', noPresets: 'Nessun preset salvato.',
            presetPlaceholder: 'Nome nuovo preset', saveHere: 'Salva qui',
            rename: 'Rinomina preset', deletePreset: 'Elimina preset',
            goToPreset: 'Vai al preset', confirm: 'Conferma', cancel: 'Annulla',
            presetNameEmpty: 'Scrivi un nome per il preset.',
            presetNameTaken: 'Esiste gia un preset con questo nome.',
            speedcams: 'Telecamere e autovelox',
            noCameras: 'Nessuna telecamera configurata, o dati non ancora ricevuti.',
            camerasSummary: '{active}/{total} attive',
            active: 'Attiva', inactive: 'Spenta', camera: 'Telecamera',
            speedcam: 'Autovelox', noLimit: 'Senza limite',
            takePhoto: '📸 Scatta foto', gallery: '🖼 Galleria',
            hidePanel: 'Nascondi pannello',
            footer: 'WASD muovi · Mouse guarda · Rotella velocita/zoom · Shift veloce · Alt lento · F8 foto',
            galleryTitle: 'Galleria Camy', photos: 'Foto', violations: 'Violazioni',
            yourPhotos: 'Le tue foto ({count})',
            adminPhotos: 'Modalita admin: tutte le foto ({count})',
            yourViolations: 'Le tue violazioni ({count})',
            adminViolations: 'Modalita admin: tutte le violazioni ({count})',
            noPhotos: 'Nessuna foto salvata. Scattane una con F8 o /camyphoto.',
            noViolations: 'Nessuna violazione registrata.',
            deletePhoto: 'Elimina', unknownPlace: 'Posizione sconosciuta',
            photoBy: 'di {name}', close: 'Chiudi',
            police: 'Polizia Stradale', violationTitle: 'Violazione rilevata',
            detectedSpeed: 'Velocita rilevata', excess: 'Eccesso',
            plate: 'Targa', street: 'Strada', noPlate: 'Non rilevata',
            noImage: 'Nessuna immagine',
            violationMessage: 'Si comunica che il veicolo targato {plate} e stato rilevato a {speed} km/h in {street}, dove il limite vigente e di {limit} km/h (eccesso di {excess} km/h). La violazione e stata registrata e trasmessa agli organi competenti.',
        },
        en: {
            language: 'Language', speed: 'Speed', letterbox: 'Letterbox',
            crosshair: 'Crosshair', collision: 'Collision', loop: 'Loop path',
            cinematicPath: 'Cinematic path',
            keyframesHint: 'keyframes · press K to add one',
            addKeyframe: '+ Keyframe', play: '▶ Play', playing: '▶ Playing',
            pause: '⏸ Pause', clear: 'Clear',
            segmentTime: 'Segment duration (s)', playSpeed: 'Playback speed',
            presets: 'Position presets', noPresets: 'No saved presets.',
            presetPlaceholder: 'New preset name', saveHere: 'Save here',
            rename: 'Rename preset', deletePreset: 'Delete preset',
            goToPreset: 'Go to preset', confirm: 'Confirm', cancel: 'Cancel',
            presetNameEmpty: 'Enter a name for the preset.',
            presetNameTaken: 'A preset with this name already exists.',
            speedcams: 'Cameras and speed cameras',
            noCameras: 'No cameras configured, or data not received yet.',
            camerasSummary: '{active}/{total} active',
            active: 'Active', inactive: 'Off', camera: 'Camera',
            speedcam: 'Speed camera', noLimit: 'No limit',
            takePhoto: '📸 Take photo', gallery: '🖼 Gallery',
            hidePanel: 'Hide panel',
            footer: 'WASD move · Mouse look · Wheel speed/zoom · Shift fast · Alt slow · F8 photo',
            galleryTitle: 'Camy gallery', photos: 'Photos', violations: 'Violations',
            yourPhotos: 'Your photos ({count})',
            adminPhotos: 'Admin mode: all photos ({count})',
            yourViolations: 'Your violations ({count})',
            adminViolations: 'Admin mode: all violations ({count})',
            noPhotos: 'No saved photos. Take one with F8 or /camyphoto.',
            noViolations: 'No violations recorded.',
            deletePhoto: 'Delete', unknownPlace: 'Unknown location',
            photoBy: 'by {name}', close: 'Close',
            police: 'Highway Patrol', violationTitle: 'Violation detected',
            detectedSpeed: 'Detected speed', excess: 'Excess',
            plate: 'Plate', street: 'Street', noPlate: 'Not detected',
            noImage: 'No image',
            violationMessage: 'Please be advised that the vehicle with plate {plate} was recorded at {speed} km/h on {street}, where the speed limit in force is {limit} km/h (excess of {excess} km/h). The violation has been recorded and forwarded to the competent authorities.',
        },
        fr: {
            language: 'Langue', speed: 'Vitesse', letterbox: 'Letterbox',
            crosshair: 'Réticule', collision: 'Collision', loop: 'Boucle du trajet',
            cinematicPath: 'Trajet cinématique',
            keyframesHint: 'images clés · touche K pour en ajouter une',
            addKeyframe: '+ Image clé', play: '▶ Lire', playing: '▶ Lecture en cours',
            pause: '⏸ Pause', clear: 'Effacer',
            segmentTime: 'Durée du segment (s)', playSpeed: 'Vitesse de lecture',
            presets: 'Positions prédéfinies', noPresets: 'Aucun préréglage enregistré.',
            presetPlaceholder: 'Nom du nouveau préréglage', saveHere: 'Enregistrer ici',
            rename: 'Renommer le préréglage', deletePreset: 'Supprimer le préréglage',
            goToPreset: 'Aller au préréglage', confirm: 'Confirmer', cancel: 'Annuler',
            presetNameEmpty: 'Saisissez un nom pour le préréglage.',
            presetNameTaken: 'Un préréglage portant ce nom existe déjà.',
            speedcams: 'Caméras et radars',
            noCameras: 'Aucune caméra configurée, ou données pas encore reçues.',
            camerasSummary: '{active}/{total} actives',
            active: 'Active', inactive: 'Éteinte', camera: 'Caméra',
            speedcam: 'Radar', noLimit: 'Sans limite',
            takePhoto: '📸 Prendre une photo', gallery: '🖼 Galerie',
            hidePanel: 'Masquer le panneau',
            footer: 'WASD déplacer · Souris regarder · Molette vitesse/zoom · Maj rapide · Alt lent · F8 photo',
            galleryTitle: 'Galerie Camy', photos: 'Photos', violations: 'Infractions',
            yourPhotos: 'Vos photos ({count})',
            adminPhotos: 'Mode admin : toutes les photos ({count})',
            yourViolations: 'Vos infractions ({count})',
            adminViolations: 'Mode admin : toutes les infractions ({count})',
            noPhotos: 'Aucune photo enregistrée. Prenez-en une avec F8 ou /camyphoto.',
            noViolations: 'Aucune infraction enregistrée.',
            deletePhoto: 'Supprimer', unknownPlace: 'Lieu inconnu',
            photoBy: 'par {name}', close: 'Fermer',
            police: 'Police de la route', violationTitle: 'Infraction constatée',
            detectedSpeed: 'Vitesse constatée', excess: 'Excès',
            plate: 'Plaque', street: 'Rue', noPlate: 'Non relevée',
            noImage: 'Aucune image',
            violationMessage: 'Il est porté à votre connaissance que le véhicule immatriculé {plate} a été contrôlé à {speed} km/h sur {street}, où la limite en vigueur est de {limit} km/h (excès de {excess} km/h). L’infraction a été enregistrée et transmise aux autorités compétentes.',
        },
        es: {
            language: 'Idioma', speed: 'Velocidad', letterbox: 'Letterbox',
            crosshair: 'Mira', collision: 'Colisión', loop: 'Repetir ruta',
            cinematicPath: 'Ruta cinematográfica',
            keyframesHint: 'fotogramas clave · tecla K para añadir uno',
            addKeyframe: '+ Fotograma', play: '▶ Reproducir', playing: '▶ Reproduciendo',
            pause: '⏸ Pausa', clear: 'Limpiar',
            segmentTime: 'Duración del segmento (s)', playSpeed: 'Velocidad de reproducción',
            presets: 'Posiciones guardadas', noPresets: 'No hay posiciones guardadas.',
            presetPlaceholder: 'Nombre de la nueva posición', saveHere: 'Guardar aquí',
            rename: 'Renombrar posición', deletePreset: 'Eliminar posición',
            goToPreset: 'Ir a la posición', confirm: 'Confirmar', cancel: 'Cancelar',
            presetNameEmpty: 'Escribe un nombre para la posición.',
            presetNameTaken: 'Ya existe una posición con este nombre.',
            speedcams: 'Cámaras y radares',
            noCameras: 'No hay cámaras configuradas o aún no se han recibido datos.',
            camerasSummary: '{active}/{total} activas',
            active: 'Activa', inactive: 'Apagada', camera: 'Cámara',
            speedcam: 'Radar', noLimit: 'Sin límite',
            takePhoto: '📸 Hacer foto', gallery: '🖼 Galería',
            hidePanel: 'Ocultar panel',
            footer: 'WASD mover · Ratón mirar · Rueda velocidad/zoom · Shift rápido · Alt lento · F8 foto',
            galleryTitle: 'Galería Camy', photos: 'Fotos', violations: 'Infracciones',
            yourPhotos: 'Tus fotos ({count})',
            adminPhotos: 'Modo admin: todas las fotos ({count})',
            yourViolations: 'Tus infracciones ({count})',
            adminViolations: 'Modo admin: todas las infracciones ({count})',
            noPhotos: 'No hay fotos guardadas. Haz una con F8 o /camyphoto.',
            noViolations: 'No hay infracciones registradas.',
            deletePhoto: 'Eliminar', unknownPlace: 'Ubicación desconocida',
            photoBy: 'de {name}', close: 'Cerrar',
            police: 'Policía de Tráfico', violationTitle: 'Infracción detectada',
            detectedSpeed: 'Velocidad detectada', excess: 'Exceso',
            plate: 'Matrícula', street: 'Calle', noPlate: 'No detectada',
            noImage: 'Sin imagen',
            violationMessage: 'Se comunica que el vehículo con matrícula {plate} fue detectado a {speed} km/h en {street}, donde el límite vigente es de {limit} km/h (exceso de {excess} km/h). La infracción ha sido registrada y remitida a las autoridades competentes.',
        },
        pt: {
            language: 'Idioma', speed: 'Velocidade', letterbox: 'Letterbox',
            crosshair: 'Mira', collision: 'Colisão', loop: 'Repetir percurso',
            cinematicPath: 'Percurso cinematográfico',
            keyframesHint: 'quadros-chave · tecla K para adicionar um',
            addKeyframe: '+ Quadro-chave', play: '▶ Reproduzir', playing: '▶ A reproduzir',
            pause: '⏸ Pausa', clear: 'Limpar',
            segmentTime: 'Duração do segmento (s)', playSpeed: 'Velocidade de reprodução',
            presets: 'Posições guardadas', noPresets: 'Sem posições guardadas.',
            presetPlaceholder: 'Nome da nova posição', saveHere: 'Guardar aqui',
            rename: 'Renomear posição', deletePreset: 'Eliminar posição',
            goToPreset: 'Ir para a posição', confirm: 'Confirmar', cancel: 'Cancelar',
            presetNameEmpty: 'Escreva um nome para a posição.',
            presetNameTaken: 'Já existe uma posição com este nome.',
            speedcams: 'Câmaras e radares',
            noCameras: 'Sem câmaras configuradas, ou dados ainda não recebidos.',
            camerasSummary: '{active}/{total} ativas',
            active: 'Ativa', inactive: 'Desligada', camera: 'Câmara',
            speedcam: 'Radar', noLimit: 'Sem limite',
            takePhoto: '📸 Tirar foto', gallery: '🖼 Galeria',
            hidePanel: 'Ocultar painel',
            footer: 'WASD mover · Rato olhar · Roda velocidade/zoom · Shift rápido · Alt lento · F8 foto',
            galleryTitle: 'Galeria Camy', photos: 'Fotos', violations: 'Infrações',
            yourPhotos: 'As suas fotos ({count})',
            adminPhotos: 'Modo admin: todas as fotos ({count})',
            yourViolations: 'As suas infrações ({count})',
            adminViolations: 'Modo admin: todas as infrações ({count})',
            noPhotos: 'Sem fotos guardadas. Tire uma com F8 ou /camyphoto.',
            noViolations: 'Sem infrações registadas.',
            deletePhoto: 'Eliminar', unknownPlace: 'Local desconhecido',
            photoBy: 'de {name}', close: 'Fechar',
            police: 'Polícia de Trânsito', violationTitle: 'Infração detetada',
            detectedSpeed: 'Velocidade detetada', excess: 'Excesso',
            plate: 'Matrícula', street: 'Rua', noPlate: 'Não detetada',
            noImage: 'Sem imagem',
            violationMessage: 'Comunica-se que o veículo de matrícula {plate} foi detetado a {speed} km/h em {street}, onde o limite em vigor é de {limit} km/h (excesso de {excess} km/h). A infração foi registada e transmitida às autoridades competentes.',
        },
        de: {
            language: 'Sprache', speed: 'Geschwindigkeit', letterbox: 'Letterbox',
            crosshair: 'Fadenkreuz', collision: 'Kollision', loop: 'Pfad wiederholen',
            cinematicPath: 'Kamerafahrt',
            keyframesHint: 'Keyframes · Taste K zum Hinzufügen',
            addKeyframe: '+ Keyframe', play: '▶ Abspielen', playing: '▶ Wiedergabe läuft',
            pause: '⏸ Pause', clear: 'Leeren',
            segmentTime: 'Segmentdauer (s)', playSpeed: 'Wiedergabegeschwindigkeit',
            presets: 'Gespeicherte Positionen', noPresets: 'Keine Positionen gespeichert.',
            presetPlaceholder: 'Name der neuen Position', saveHere: 'Hier speichern',
            rename: 'Position umbenennen', deletePreset: 'Position löschen',
            goToPreset: 'Zur Position', confirm: 'Bestätigen', cancel: 'Abbrechen',
            presetNameEmpty: 'Bitte einen Namen für die Position eingeben.',
            presetNameTaken: 'Eine Position mit diesem Namen existiert bereits.',
            speedcams: 'Kameras und Blitzer',
            noCameras: 'Keine Kameras konfiguriert oder Daten noch nicht erhalten.',
            camerasSummary: '{active}/{total} aktiv',
            active: 'Aktiv', inactive: 'Aus', camera: 'Kamera',
            speedcam: 'Blitzer', noLimit: 'Kein Limit',
            takePhoto: '📸 Foto aufnehmen', gallery: '🖼 Galerie',
            hidePanel: 'Panel ausblenden',
            footer: 'WASD bewegen · Maus schauen · Rad Geschwindigkeit/Zoom · Shift schnell · Alt langsam · F8 Foto',
            galleryTitle: 'Camy-Galerie', photos: 'Fotos', violations: 'Verstöße',
            yourPhotos: 'Deine Fotos ({count})',
            adminPhotos: 'Admin-Modus: alle Fotos ({count})',
            yourViolations: 'Deine Verstöße ({count})',
            adminViolations: 'Admin-Modus: alle Verstöße ({count})',
            noPhotos: 'Keine Fotos gespeichert. Nimm eins mit F8 oder /camyphoto auf.',
            noViolations: 'Keine Verstöße registriert.',
            deletePhoto: 'Löschen', unknownPlace: 'Unbekannter Ort',
            photoBy: 'von {name}', close: 'Schließen',
            police: 'Verkehrspolizei', violationTitle: 'Verstoß festgestellt',
            detectedSpeed: 'Gemessene Geschwindigkeit', excess: 'Überschreitung',
            plate: 'Kennzeichen', street: 'Straße', noPlate: 'Nicht erkannt',
            noImage: 'Kein Bild',
            violationMessage: 'Es wird mitgeteilt, dass das Fahrzeug mit dem Kennzeichen {plate} in der Straße {street} mit {speed} km/h gemessen wurde, wo eine Höchstgeschwindigkeit von {limit} km/h gilt (Überschreitung um {excess} km/h). Der Verstoß wurde registriert und an die zuständigen Behörden übermittelt.',
        },
    };

    var state = {
        mode: 'freecam',
        letterbox: false,
        crosshair: false,
        playing: false,
        locale: 'it',
        presets: [],        // normalizzati: { id, name, fov }
        editingPreset: null, // nome del preset in rinomina, o null
        cameras: [],        // normalizzate, vedi normalizeCamera
        photos: [],
        violations: [],     // normalizzate, vedi normalizeViolation
        isAdmin: false,
        galleryTab: 'photos',
    };

    function t(key, vars) {
        var dict = I18N[state.locale] || I18N.it;
        var text = dict[key] || I18N.it[key] || key;
        if (vars) {
            Object.keys(vars).forEach(function (name) {
                text = text.split('{' + name + '}').join(String(vars[name]));
            });
        }
        return text;
    }

    function applyLocale(code, notify) {
        code = String(code || '').toLowerCase().slice(0, 2);
        if (LOCALES.indexOf(code) === -1) code = 'it';
        state.locale = code;
        document.documentElement.lang = code;
        $('locale-select').value = code;

        document.querySelectorAll('[data-i18n]').forEach(function (el) {
            el.textContent = t(el.dataset.i18n);
        });
        $('preset-name').placeholder = t('presetPlaceholder');
        $('btn-close').title = t('close') + ' (Esc)';
        $('btn-gallery-close').title = t('close');
        $('vt-close').title = t('close');
        $('btn-play').textContent = state.playing ? t('playing') : t('play');
        hidePresetError();

        // Le liste dinamiche vanno ridisegnate con le nuove etichette.
        renderPresets();
        renderCameras();
        renderGalleryTab();
        if (currentViolation && !toast.classList.contains('hidden')) {
            fillViolation(currentViolation);
        }
        if (notify) post('setLocale', { locale: code });
    }

    // ------------------------------------------------------------------
    // Utilita
    // ------------------------------------------------------------------
    function escapeHtml(text) {
        var div = document.createElement('div');
        div.textContent = text == null ? '' : String(text);
        return div.innerHTML;
    }

    function num(value, fallback) {
        var n = parseFloat(value);
        return isFinite(n) ? n : (fallback || 0);
    }

    function firstOf(obj, keys) {
        for (var i = 0; i < keys.length; i++) {
            if (obj && obj[keys[i]] != null && obj[keys[i]] !== '') return obj[keys[i]];
        }
        return null;
    }

    function safeImageUrl(url) {
        if (typeof url !== 'string') return null;
        return /^(https?:\/\/|data:image\/)/i.test(url) ? url : null;
    }

    // ------------------------------------------------------------------
    // Rendering stato camera (invariato rispetto alla 1.0.0, piu locale e
    // preset come oggetti oltre che come semplici nomi)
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
                'X ' + num(s.coords.x).toFixed(1) +
                ' · Y ' + num(s.coords.y).toFixed(1) +
                ' · Z ' + num(s.coords.z).toFixed(1);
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
        $('btn-play').textContent = state.playing ? t('playing') : t('play');

        if (Array.isArray(s.presets)) setPresets(s.presets);
        if (Array.isArray(s.cameras)) setCameras(s.cameras);
        if (Array.isArray(s.speedcams)) setCameras(s.speedcams);
        if (s.locale && s.locale !== state.locale) applyLocale(s.locale, false);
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

    // ------------------------------------------------------------------
    // Preset: crea / rinomina / elimina
    // In ingresso accettiamo sia l'array di nomi della 1.0.0
    // ({ presets = { 'Legion Square', ... } }) sia oggetti
    // ({ presets = { { id = 3, name = '...', fov = 50 }, ... } }).
    // ------------------------------------------------------------------
    function normalizePreset(raw) {
        if (typeof raw === 'string') return { id: null, name: raw, fov: null };
        if (!raw || typeof raw !== 'object') return null;
        var name = firstOf(raw, ['name', 'label', 'title']);
        if (!name) return null;
        return {
            id: raw.id != null ? raw.id : null,
            name: String(name),
            fov: typeof raw.fov === 'number' ? raw.fov : null,
        };
    }

    function setPresets(list) {
        state.presets = (list || []).map(normalizePreset).filter(Boolean);
        if (state.editingPreset &&
            !state.presets.some(function (p) { return p.name === state.editingPreset; })) {
            state.editingPreset = null;
        }
        renderPresets();
    }

    function presetNameTaken(name, exceptName) {
        var wanted = name.trim().toLowerCase();
        return state.presets.some(function (p) {
            return p.name.toLowerCase() === wanted && p.name !== exceptName;
        });
    }

    function showPresetError(message) {
        var el = $('preset-error');
        el.textContent = message;
        el.classList.remove('hidden');
    }

    function hidePresetError() {
        var el = $('preset-error');
        if (el) el.classList.add('hidden');
    }

    function miniButton(text, title, className, onClick) {
        var btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'mini-btn' + (className ? ' ' + className : '');
        btn.textContent = text;
        btn.title = title;
        btn.addEventListener('click', onClick);
        return btn;
    }

    function renderPresets() {
        var list = $('preset-list');
        list.innerHTML = '';
        $('preset-empty').classList.toggle('hidden', state.presets.length > 0);

        state.presets.forEach(function (preset) {
            var row = document.createElement('div');
            row.className = 'preset-row';

            if (state.editingPreset === preset.name) {
                row.classList.add('editing');
                var input = document.createElement('input');
                input.type = 'text';
                input.maxLength = 40;
                input.value = preset.name;
                input.setAttribute('aria-label', t('rename'));

                var confirmRename = function () {
                    var newName = input.value.trim();
                    if (!newName) { showPresetError(t('presetNameEmpty')); input.focus(); return; }
                    if (newName === preset.name) {
                        state.editingPreset = null;
                        hidePresetError();
                        renderPresets();
                        return;
                    }
                    if (presetNameTaken(newName, preset.name)) {
                        showPresetError(t('presetNameTaken'));
                        input.focus();
                        return;
                    }
                    hidePresetError();
                    state.editingPreset = null;
                    post('presetRename', {
                        id: preset.id,
                        oldName: preset.name,
                        name: preset.name,
                        newName: newName,
                    });
                    // Aggiornamento ottimistico: se il Lua rimanda la lista
                    // corretta, setPresets la sostituisce comunque.
                    preset.name = newName;
                    renderPresets();
                };
                var cancelRename = function () {
                    state.editingPreset = null;
                    hidePresetError();
                    renderPresets();
                };

                input.addEventListener('keydown', function (ev) {
                    ev.stopPropagation();
                    if (ev.key === 'Enter') confirmRename();
                    if (ev.key === 'Escape') cancelRename();
                });

                row.appendChild(input);
                row.appendChild(miniButton('✓', t('confirm'), 'confirm', confirmRename));
                row.appendChild(miniButton('✕', t('cancel'), '', cancelRename));
                list.appendChild(row);
                // Il focus va messo dopo l'inserimento nel DOM.
                setTimeout(function () { input.focus(); input.select(); }, 0);
                return;
            }

            var nameBtn = document.createElement('button');
            nameBtn.type = 'button';
            nameBtn.className = 'preset-name';
            nameBtn.textContent = preset.name;
            nameBtn.title = t('goToPreset') + ' ' + preset.name;
            nameBtn.addEventListener('click', function () {
                post('loadPreset', { id: preset.id, name: preset.name });
            });
            row.appendChild(nameBtn);

            if (preset.fov != null) {
                var meta = document.createElement('span');
                meta.className = 'preset-meta';
                meta.textContent = 'FOV ' + Math.round(preset.fov);
                row.appendChild(meta);
            }

            row.appendChild(miniButton('✎', t('rename'), '', function () {
                state.editingPreset = preset.name;
                hidePresetError();
                renderPresets();
            }));
            row.appendChild(miniButton('✕', t('deletePreset'), 'danger', function () {
                postWithFallback('presetDelete', 'deletePreset', {
                    id: preset.id,
                    name: preset.name,
                });
                state.presets = state.presets.filter(function (p) { return p !== preset; });
                renderPresets();
            }));
            list.appendChild(row);
        });
    }

    function createPresetFromInput() {
        var input = $('preset-name');
        var name = input.value.trim();
        if (!name) { showPresetError(t('presetNameEmpty')); input.focus(); return; }
        if (presetNameTaken(name, null)) {
            showPresetError(t('presetNameTaken'));
            input.focus();
            return;
        }
        hidePresetError();
        postWithFallback('presetCreate', 'savePreset', { name: name });
        input.value = '';
    }

    // ------------------------------------------------------------------
    // Telecamere / autovelox: pannello di stato
    // Campi accettati per ogni camera (il Lua puo mandare quelli che ha):
    //   id, name/label, street, zone/area, limit/speedLimit/maxSpeed,
    //   active/enabled/on (se assente la camera si considera attiva),
    //   type ('speedcam' | 'camera'), distance (metri, opzionale)
    // ------------------------------------------------------------------
    function normalizeCamera(raw) {
        if (!raw || typeof raw !== 'object') return null;
        var limit = firstOf(raw, ['limit', 'speedLimit', 'maxSpeed', 'speed_limit']);
        var active = firstOf(raw, ['active', 'enabled', 'on', 'isActive']);
        return {
            id: raw.id != null ? raw.id : null,
            name: String(firstOf(raw, ['label', 'name', 'street', 'zone']) || t('camera')),
            street: firstOf(raw, ['street', 'road']),
            zone: firstOf(raw, ['zone', 'area', 'district']),
            limit: limit != null ? Math.round(num(limit)) : null,
            active: active == null ? true : !!active,
            type: String(raw.type || (limit != null ? 'speedcam' : 'camera')),
            distance: typeof raw.distance === 'number' ? raw.distance : null,
        };
    }

    function setCameras(list) {
        state.cameras = (list || []).map(normalizeCamera).filter(Boolean);
        renderCameras();
    }

    function limitSign(limit, small) {
        var sign = document.createElement('span');
        sign.className = 'limit-sign' + (small ? ' small' : '') + (limit == null ? ' none' : '');
        sign.textContent = limit == null ? '—' : String(limit);
        sign.title = limit == null ? t('noLimit') : limit + ' km/h';
        return sign;
    }

    function renderCameras() {
        var list = $('speedcam-list');
        list.innerHTML = '';
        $('speedcam-empty').classList.toggle('hidden', state.cameras.length > 0);

        var activeCount = state.cameras.filter(function (c) { return c.active; }).length;
        var summary = $('speedcam-summary');
        summary.textContent = state.cameras.length
            ? t('camerasSummary', { active: activeCount, total: state.cameras.length })
            : '—';
        summary.classList.toggle('has-active', activeCount > 0);

        state.cameras.forEach(function (cam) {
            var row = document.createElement('div');
            row.className = 'speedcam-row' + (cam.active ? '' : ' is-off');

            var dot = document.createElement('span');
            dot.className = 'cam-dot' + (cam.active ? ' on' : '');
            row.appendChild(dot);

            var main = document.createElement('div');
            main.className = 'cam-main';
            var title = document.createElement('strong');
            title.textContent = cam.name;
            main.appendChild(title);

            var parts = [];
            parts.push(cam.type === 'speedcam' ? t('speedcam') : t('camera'));
            if (cam.zone && cam.zone !== cam.name) parts.push(String(cam.zone));
            if (cam.street && cam.street !== cam.name && cam.street !== cam.zone) {
                parts.push(String(cam.street));
            }
            if (cam.distance != null) {
                parts.push(cam.distance >= 1000
                    ? (cam.distance / 1000).toFixed(1) + ' km'
                    : Math.round(cam.distance) + ' m');
            }
            var sub = document.createElement('small');
            sub.textContent = parts.join(' · ');
            main.appendChild(sub);
            row.appendChild(main);

            var stateLabel = document.createElement('span');
            stateLabel.className = 'cam-state' + (cam.active ? ' on' : '');
            stateLabel.textContent = cam.active ? t('active') : t('inactive');
            row.appendChild(stateLabel);

            row.appendChild(limitSign(cam.limit, false));
            list.appendChild(row);
        });
    }

    // ------------------------------------------------------------------
    // Galleria con tab Foto / Violazioni
    // ------------------------------------------------------------------
    function normalizeViolation(raw) {
        if (!raw || typeof raw !== 'object') return null;
        var speed = Math.round(num(firstOf(raw, ['speed', 'detectedSpeed', 'kmh'])));
        var limit = Math.round(num(firstOf(raw, ['limit', 'speedLimit', 'maxSpeed'])));
        var excessRaw = firstOf(raw, ['excess', 'over', 'delta']);
        return {
            id: raw.id != null ? raw.id : null,
            speed: speed,
            limit: limit,
            excess: excessRaw != null ? Math.round(num(excessRaw)) : Math.max(0, speed - limit),
            plate: firstOf(raw, ['plate', 'plateText', 'vehiclePlate']),
            street: firstOf(raw, ['street', 'zone', 'location']),
            imageUrl: safeImageUrl(firstOf(raw, ['imageUrl', 'image_url', 'photo', 'url'])),
            playerName: firstOf(raw, ['playerName', 'player_name', 'name']),
            status: firstOf(raw, ['status', 'state']),
            createdAt: firstOf(raw, ['createdAt', 'created_at', 'date', 'timestamp']),
            message: raw.message || null,
        };
    }

    function setViolations(list) {
        state.violations = (list || []).map(normalizeViolation).filter(Boolean);
        renderGalleryTab();
    }

    function openLightbox(imageUrl, caption) {
        $('lightbox-img').src = imageUrl;
        $('lightbox-caption').textContent = caption || '';
        lightbox.classList.remove('hidden');
    }

    function renderPhotos() {
        var grid = $('gallery-grid');
        grid.innerHTML = '';
        $('gallery-empty').classList.toggle('hidden', state.photos.length > 0);

        state.photos.forEach(function (photo) {
            var card = document.createElement('article');
            card.className = 'photo-card';
            card.dataset.id = photo.id;

            var img = document.createElement('img');
            img.src = safeImageUrl(photo.imageUrl) || '';
            img.alt = photo.playerName || 'Camy';
            img.loading = 'lazy';
            img.addEventListener('click', function () {
                if (!safeImageUrl(photo.imageUrl)) return;
                openLightbox(photo.imageUrl,
                    (photo.street || '') + ' · ' + (photo.mode || '') +
                    ' · FOV ' + Math.round(photo.fov || 50) +
                    (photo.playerName ? ' · ' + photo.playerName : ''));
            });
            card.appendChild(img);

            var meta = document.createElement('div');
            meta.className = 'photo-meta';
            meta.innerHTML =
                '<strong>' + escapeHtml(photo.street || t('unknownPlace')) + '</strong>' +
                escapeHtml(photo.mode || '') + ' · FOV ' + Math.round(photo.fov || 50) + '<br>' +
                escapeHtml(photo.coords || '') + '<br>' +
                escapeHtml(photo.createdAt || '') +
                (state.isAdmin && photo.playerName
                    ? '<br>' + escapeHtml(t('photoBy', { name: photo.playerName }))
                    : '');
            var del = document.createElement('button');
            del.className = 'del';
            del.textContent = t('deletePhoto');
            del.addEventListener('click', function () {
                post('deletePhoto', { id: photo.id });
            });
            meta.appendChild(document.createElement('br'));
            meta.appendChild(del);
            card.appendChild(meta);
            grid.appendChild(card);
        });
    }

    function renderViolations() {
        var grid = $('violations-grid');
        grid.innerHTML = '';
        $('violations-empty').classList.toggle('hidden', state.violations.length > 0);

        state.violations.forEach(function (v) {
            var card = document.createElement('article');
            card.className = 'violation-card';
            if (v.id != null) card.dataset.id = v.id;

            if (v.imageUrl) {
                var img = document.createElement('img');
                img.src = v.imageUrl;
                img.alt = v.plate || t('violations');
                img.loading = 'lazy';
                img.addEventListener('click', function () {
                    openLightbox(v.imageUrl,
                        (v.plate || '') + ' · ' + v.speed + '/' + v.limit + ' km/h' +
                        (v.street ? ' · ' + v.street : ''));
                });
                card.appendChild(img);
            } else {
                var noImg = document.createElement('div');
                noImg.className = 'violation-noimg';
                noImg.textContent = t('noImage');
                card.appendChild(noImg);
            }

            var meta = document.createElement('div');
            meta.className = 'violation-meta';

            var title = document.createElement('strong');
            title.textContent = v.street || t('unknownPlace');
            meta.appendChild(title);

            var figures = document.createElement('div');
            figures.className = 'violation-figures';
            var speedEl = document.createElement('span');
            speedEl.className = 'fig-speed';
            speedEl.innerHTML = v.speed + ' <small>km/h</small>';
            figures.appendChild(speedEl);
            figures.appendChild(limitSign(v.limit || null, true));
            var excessEl = document.createElement('span');
            excessEl.className = 'excess-chip';
            excessEl.textContent = '+' + v.excess + ' km/h';
            figures.appendChild(excessEl);
            meta.appendChild(figures);

            var lines = [];
            if (v.plate) lines.push('<span class="plate-chip">' + escapeHtml(v.plate) + '</span>');
            if (v.status) lines.push('<span class="status-chip">' + escapeHtml(v.status) + '</span>');
            if (lines.length) {
                var chips = document.createElement('div');
                chips.innerHTML = lines.join(' ');
                meta.appendChild(chips);
            }
            var when = document.createElement('div');
            when.textContent =
                (v.createdAt || '') +
                (state.isAdmin && v.playerName
                    ? (v.createdAt ? ' · ' : '') + t('photoBy', { name: v.playerName })
                    : '');
            meta.appendChild(when);

            card.appendChild(meta);
            grid.appendChild(card);
        });
    }

    function renderGalleryTab() {
        var onPhotos = state.galleryTab === 'photos';
        $('tab-photos').classList.toggle('active', onPhotos);
        $('tab-violations').classList.toggle('active', !onPhotos);
        $('tab-photos').setAttribute('aria-selected', onPhotos ? 'true' : 'false');
        $('tab-violations').setAttribute('aria-selected', onPhotos ? 'false' : 'true');
        $('tab-photos-count').textContent = state.photos.length;
        $('tab-violations-count').textContent = state.violations.length;
        $('gallery-grid').classList.toggle('hidden', !onPhotos);
        $('violations-grid').classList.toggle('hidden', onPhotos);
        if (onPhotos) {
            $('violations-empty').classList.add('hidden');
            $('gallery-subtitle').textContent = state.isAdmin
                ? t('adminPhotos', { count: state.photos.length })
                : t('yourPhotos', { count: state.photos.length });
            renderPhotos();
        } else {
            $('gallery-empty').classList.add('hidden');
            $('gallery-subtitle').textContent = state.isAdmin
                ? t('adminViolations', { count: state.violations.length })
                : t('yourViolations', { count: state.violations.length });
            renderViolations();
        }
    }

    function setGalleryTab(tab) {
        state.galleryTab = tab === 'violations' ? 'violations' : 'photos';
        renderGalleryTab();
    }

    // Compatibilita 1.0.0: { action = 'gallery', photos = {...}, isAdmin }
    // La 1.1.0 puo includere anche violations nello stesso messaggio.
    function renderGallery(photos, isAdmin, violations) {
        state.photos = Array.isArray(photos) ? photos : [];
        state.isAdmin = !!isAdmin;
        if (Array.isArray(violations)) {
            state.violations = violations.map(normalizeViolation).filter(Boolean);
        }
        gallery.classList.remove('hidden');
        renderGalleryTab();
    }

    // ------------------------------------------------------------------
    // Toast violazione autovelox
    // Compare anche a pannello chiuso (si sta guidando): niente focus,
    // countdown visibile, pausa al passaggio del mouse, coda se arrivano
    // piu violazioni di fila. Chiusura manuale o a tempo scaduto: in
    // entrambi i casi avvisiamo il Lua con closeViolation.
    // ------------------------------------------------------------------
    var violationQueue = [];
    var currentViolation = null;
    var toastTimer = null;
    var toastDeadline = 0;
    var toastRemaining = 0;
    var toastDuration = 0;

    function fillViolation(v) {
        $('vt-speed').textContent = v.speed;
        $('vt-limit').textContent = v.limit;
        $('vt-excess').textContent = '+' + v.excess;
        $('vt-plate').textContent = v.plate || t('noPlate');
        $('vt-street').textContent = v.street || t('unknownPlace');
        // Testo formale: quello del server se lo manda, altrimenti lo
        // componiamo noi nella lingua corrente.
        $('vt-message').textContent = v.message || t('violationMessage', {
            plate: v.plate || t('noPlate'),
            speed: v.speed,
            limit: v.limit,
            excess: v.excess,
            street: v.street || t('unknownPlace'),
        });
    }

    function updateCountdownBar() {
        var ratio = toastDuration > 0
            ? Math.max(0, Math.min(1, toastRemaining / toastDuration))
            : 0;
        $('vt-countdown-bar').style.transform = 'scaleX(' + ratio + ')';
    }

    function startToastTimer() {
        stopToastTimer();
        toastDeadline = Date.now() + toastRemaining;
        toastTimer = setInterval(function () {
            toastRemaining = toastDeadline - Date.now();
            updateCountdownBar();
            if (toastRemaining <= 0) closeViolation(true);
        }, 50);
    }

    function stopToastTimer() {
        if (toastTimer) {
            clearInterval(toastTimer);
            toastTimer = null;
        }
    }

    function showNextViolation() {
        if (currentViolation || violationQueue.length === 0) return;
        currentViolation = violationQueue.shift();
        fillViolation(currentViolation);
        toastDuration = currentViolation.durationMs;
        toastRemaining = toastDuration;
        updateCountdownBar();
        toast.classList.remove('hidden', 'leaving');
        startToastTimer();
    }

    function queueViolation(raw) {
        var v = normalizeViolation(raw) || {
            id: null, speed: 0, limit: 0, excess: 0,
            plate: null, street: null, message: null,
        };
        // Durata: durationMs, oppure duration in secondi (o ms se > 100).
        var duration = firstOf(raw || {}, ['durationMs', 'duration', 'timeout']);
        if (duration == null) {
            v.durationMs = 12000;
        } else {
            duration = num(duration, 12);
            v.durationMs = duration > 100 ? duration : duration * 1000;
        }
        v.durationMs = Math.max(3000, Math.min(60000, v.durationMs));
        violationQueue.push(v);
        showNextViolation();
    }

    function closeViolation(expired) {
        if (!currentViolation) return;
        stopToastTimer();
        var closed = currentViolation;
        currentViolation = null;
        toast.classList.add('leaving');
        post('closeViolation', { id: closed.id, expired: !!expired });
        setTimeout(function () {
            toast.classList.add('hidden');
            toast.classList.remove('leaving');
            showNextViolation();
        }, 300);
    }

    $('vt-close').addEventListener('click', function () { closeViolation(false); });
    toast.addEventListener('mouseenter', function () {
        if (!currentViolation) return;
        toastRemaining = Math.max(0, toastDeadline - Date.now());
        stopToastTimer();
        updateCountdownBar();
    });
    toast.addEventListener('mouseleave', function () {
        if (currentViolation && !toastTimer) startToastTimer();
    });

    // ------------------------------------------------------------------
    // Messaggi dal client Lua
    // ------------------------------------------------------------------
    window.addEventListener('message', function (event) {
        var data = event.data || {};
        // 1.0.0 usa `action`, le novita 1.1.0 usano `type`: stesso handler.
        var kind = data.action || data.type;
        switch (kind) {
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
                renderState(data.state || data);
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
                renderGallery(data.photos || [], !!data.isAdmin, data.violations);
                break;
            case 'galleryClose':
                gallery.classList.add('hidden');
                lightbox.classList.add('hidden');
                break;
            case 'galleryDeleted': {
                state.photos = state.photos.filter(function (p) {
                    return String(p.id) !== String(data.id);
                });
                renderGalleryTab();
                break;
            }
            // --- Novita 1.1.0 ---
            case 'toast':
                // Formato client 1.1.0: { action='toast', type='violation',
                // title, message, duration (ms), data = { speed, limit, ... } }
                if (data.type === 'violation') {
                    var payload = {};
                    var inner = data.data || {};
                    Object.keys(inner).forEach(function (k) { payload[k] = inner[k]; });
                    if (data.message && !payload.message) payload.message = data.message;
                    if (data.duration != null && payload.duration == null) {
                        payload.duration = data.duration;
                    }
                    queueViolation(payload);
                }
                break;
            case 'violation':
                queueViolation(data.data || data.violation || data);
                break;
            case 'speedcams':
            case 'cameras':
                setCameras(data.cameras || data.items || []);
                if (data.open) panel.classList.remove('hidden');
                break;
            case 'violations':
                if (typeof data.isAdmin === 'boolean') state.isAdmin = data.isAdmin;
                setViolations(data.items || data.violations || []);
                if (data.open) {
                    gallery.classList.remove('hidden');
                    setGalleryTab('violations');
                }
                break;
            case 'violationDeleted':
                state.violations = state.violations.filter(function (v) {
                    return String(v.id) !== String(data.id);
                });
                renderGalleryTab();
                break;
            case 'presets':
                setPresets(data.items || data.presets || data.names || []);
                break;
            case 'locale':
                applyLocale(data.locale || data.lang || data.code, false);
                break;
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
    $('btn-save-preset').addEventListener('click', createPresetFromInput);
    $('preset-name').addEventListener('keydown', function (ev) {
        if (ev.key === 'Enter') createPresetFromInput();
        ev.stopPropagation();
    });
    $('preset-name').addEventListener('input', hidePresetError);

    $('locale-select').addEventListener('change', function (ev) {
        applyLocale(ev.target.value, true);
    });

    document.querySelectorAll('.tabs .tab').forEach(function (btn) {
        btn.addEventListener('click', function () {
            setGalleryTab(btn.dataset.tab);
        });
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
            } else if (currentViolation) {
                closeViolation(false);
            }
        }
    });

    // Stato iniziale: italiano finche il Lua non manda la lingua scelta.
    applyLocale('it', false);
})();
