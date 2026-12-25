/*
 * THAANVI Album Studio — Remote Photoshop Automation Actions (ES3 / PS CC+)
 *
 * Upgraded:
 *   - remotePlacePhotosIntoMasks(photoPaths):
 *       * Strictly preserves exact 1 -> 2 -> 3 -> 4 photo pick order
 *       * Supports partial fill (e.g. 4 photos into 8-frame PSD leaves frames 5-8 empty!)
 *       * Ensures every placed layer is a Smart Object with verified Clipping Mask
 *       * Head-safe portrait cover-fit anchor
 *       * Never shows "Delete is not currently available" dialogs
 */

function rJsonEsc(s) {
    return String(s || "")
        .replace(/\\/g, "\\\\")
        .replace(/"/g, '\\"')
        .replace(/\r/g, "\\r")
        .replace(/\n/g, "\\n")
        .replace(/\t/g, "\\t");
}

function rJsonArr(arr) {
    var parts = [];
    if (arr && arr.length) {
        for (var i = 0; i < arr.length; i++) {
            parts.push('"' + rJsonEsc(arr[i]) + '"');
        }
    }
    return "[" + parts.join(", ") + "]";
}

function rFileNameOnly(p) {
    return String(p || "").replace(/^.*[\\\/]/, "");
}

function rIsClipped(lyr) {
    try { return Boolean(lyr && lyr.grouped === true); } catch (e) { return false; }
}

function rIsClippedVerify(doc, lyr) {
    if (!lyr) return false;
    try { if (lyr.grouped === true) return true; } catch (e1) {}
    try {
        var prev = doc.activeLayer;
        if (prev !== lyr) doc.activeLayer = lyr;
        var ref = new ActionReference();
        ref.putProperty(charIDToTypeID("Prpr"), stringIDToTypeID("group"));
        ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
        var d = executeActionGet(ref);
        var g = d.hasKey(stringIDToTypeID("group")) ? d.getBoolean(stringIDToTypeID("group")) : false;
        if (prev !== lyr) doc.activeLayer = prev;
        return g;
    } catch (e2) {}
    return false;
}

function rGetLayerId(doc, lyr) {
    try {
        var prev = doc.activeLayer;
        if (prev !== lyr) doc.activeLayer = lyr;
        var ref = new ActionReference();
        ref.putProperty(charIDToTypeID("Prpr"), charIDToTypeID("LyrI"));
        ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
        var d = executeActionGet(ref);
        var id = d.hasKey(charIDToTypeID("LyrI")) ? d.getInteger(charIDToTypeID("LyrI")) : -1;
        if (prev !== lyr) doc.activeLayer = prev;
        return id;
    } catch (e) {
        return -1;
    }
}

function rHasUserMask(doc, lyr) {
    try {
        var prev = doc.activeLayer;
        if (prev !== lyr) doc.activeLayer = lyr;
        var ref = new ActionReference();
        ref.putProperty(charIDToTypeID("Prpr"), stringIDToTypeID("hasUserMask"));
        ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
        var d = executeActionGet(ref);
        var hm = d.hasKey(stringIDToTypeID("hasUserMask")) ? d.getBoolean(stringIDToTypeID("hasUserMask")) : false;
        if (prev !== lyr) doc.activeLayer = prev;
        return hm;
    } catch (e) {
        return false;
    }
}

function rIsVectorSmartObjectDecor(name) {
    var n = String(name || "").toLowerCase();
    return (
        n.indexOf("vector smart object") !== -1 ||
        n.indexOf("flower") !== -1 ||
        n.indexOf("florel") !== -1 ||
        n.indexOf("floral") !== -1 ||
        n.indexOf("logo") !== -1 ||
        n.indexOf("ornament") !== -1 ||
        n.indexOf("ribbon") !== -1 ||
        n.indexOf("clipart") !== -1 ||
        n.indexOf("watermark") !== -1 ||
        n.indexOf("border") !== -1 ||
        n.indexOf("overlay") !== -1 ||
        n.indexOf("texture") !== -1
    );
}

function rIsExcludedFrameName(name) {
    var n = String(name || "").toLowerCase().replace(/^\s+|\s+$/g, "");
    if (!n) return false;
    if (
        n === "background" || n === "bg" ||
        /(^|[\s_\-.])(bg|background)($|[\s_\-.0-9])/.test(n) ||
        n.indexOf("flower") !== -1 ||
        n.indexOf("florel") !== -1 ||
        n.indexOf("floral") !== -1 ||
        n.indexOf("logo") !== -1 ||
        n.indexOf("overlay") !== -1 ||
        n.indexOf("shadow") !== -1 ||
        n.indexOf("border") !== -1 ||
        n.indexOf("stroke") !== -1 ||
        n.indexOf("texture") !== -1 ||
        n.indexOf("watermark") !== -1 ||
        n.indexOf("clipart") !== -1 ||
        n.indexOf("ornament") !== -1 ||
        n.indexOf("ribbon") !== -1 ||
        n.indexOf("divider") !== -1 ||
        n.indexOf("sparkle") !== -1 ||
        n.indexOf("bokeh") !== -1 ||
        n.indexOf("flare") !== -1 ||
        n.indexOf("vignette") !== -1 ||
        n.indexOf("decor") !== -1 ||
        n.indexOf("title") !== -1 ||
        n.indexOf("quote") !== -1 ||
        n.indexOf("leaf") !== -1 ||
        n.indexOf("leaves") !== -1 ||
        n.indexOf("heart") !== -1 ||
        n.indexOf("badge") !== -1 ||
        n.indexOf("sticker") !== -1
    ) {
        return true;
    }
    return false;
}

function rIsFrameNamed(name) {
    return /(^|[\s_\-.])(frame|photo|slot|mask|placeholder|candid|hero)($|[\s_\-.0-9])/i.test(String(name || ""));
}

function rGetBoundsPx(lyr) {
    var b = lyr.bounds;
    var l = b[0].as("px");
    var t = b[1].as("px");
    var r = b[2].as("px");
    var bt = b[3].as("px");
    return {
        l: l, t: t, r: r, b: bt,
        w: Math.max(1, r - l),
        h: Math.max(1, bt - t),
        cx: (l + r) / 2.0,
        cy: (t + bt) / 2.0
    };
}

function rCollectUsableFrames(doc, container, docW, docH, out) {
    var MIN_DIM = Math.max(150, Math.min(docW, docH) * 0.08);
    var MIN_AREA = docW * docH * 0.015;
    var MIN_EXPLICIT_AREA = docW * docH * 0.005;
    var layers = container.layers;
    for (var i = 0; i < layers.length; i++) {
        var lyr = layers[i];
        if (!lyr) continue;
        if (lyr.typename === "LayerSet") {
            try {
                if (!lyr.visible || lyr.allLocked) continue;
            } catch (eG) { continue; }
            rCollectUsableFrames(doc, lyr, docW, docH, out);
            continue;
        }
        try {
            if (!lyr.visible || lyr.allLocked || lyr.isBackgroundLayer) continue;
            if (rIsClipped(lyr)) continue;
            if (lyr.opacity < 90) continue;
            var k = lyr.kind;
            if (k !== LayerKind.NORMAL && k !== LayerKind.SOLIDFILL && k !== LayerKind.SMARTOBJECT) continue;
        } catch (eS) { continue; }

        var nm = String(lyr.name || "");
        var isSO = (k === LayerKind.SMARTOBJECT);
        var hasClipAbove = false;
        try {
            if (i > 0 && layers[i - 1].typename === "ArtLayer" && rIsClipped(layers[i - 1])) {
                hasClipAbove = true;
            }
        } catch (eC) {}
        var frameNamed = rIsFrameNamed(nm);
        var hasMask = rHasUserMask(doc, lyr);

        if (rIsExcludedFrameName(nm) && !frameNamed) continue;
        if (isSO && rIsVectorSmartObjectDecor(nm)) continue;

        var box = null;
        try { box = rGetBoundsPx(lyr); } catch (eB) { continue; }
        var vl = Math.max(0, box.l);
        var vt = Math.max(0, box.t);
        var vr = Math.min(docW, box.r);
        var vb = Math.min(docH, box.b);
        var vw = Math.max(0, vr - vl);
        var vh = Math.max(0, vb - vt);
        var va = vw * vh;
        var aspect = (vw > 0 && vh > 0) ? Math.max(vw / vh, vh / vw) : 999;

        if (vw < 150 || vh < 150 || aspect > 6.0) continue;

        var isExplicit = frameNamed || hasClipAbove || hasMask || (isSO && va >= MIN_AREA && va < docW * docH * 0.85);
        if (isExplicit) {
            if (va < MIN_EXPLICIT_AREA) continue;
        } else {
            if (vw < MIN_DIM || vh < MIN_DIM || va < MIN_AREA) continue;
            if (vw >= docW * 0.90 && vh >= docH * 0.90) continue;
            if (vw >= docW * 0.48 && vh >= docH * 0.97) continue;
        }

        var score = 1;
        if (frameNamed) score += 10;
        if (hasClipAbove) score += 8;
        if (hasMask) score += 6;
        if (isSO) score += 5;

        out.push({
            layer: lyr,
            id: rGetLayerId(doc, lyr),
            name: nm,
            box: box,
            area: va,
            isSO: isSO,
            hasMask: hasMask,
            hasClipAbove: hasClipAbove,
            frameNamed: frameNamed,
            score: score
        });
    }
}

function rSortFramesVisual(entries, docW) {
    if (!entries || entries.length <= 1) return entries || [];
    entries.sort(function (a, b) {
        var halfW = docW / 2.0;
        var pageA = a.box.cx <= halfW ? 0 : 1;
        var pageB = b.box.cx <= halfW ? 0 : 1;
        if (pageA !== pageB) return pageA - pageB;
        if (Math.abs(a.box.t - b.box.t) > 160) return a.box.t - b.box.t;
        return a.box.l - b.box.l;
    });
    return entries;
}

function rDetectFrames(doc) {
    var docW = doc.width.as("px");
    var docH = doc.height.as("px");
    var all = [];
    rCollectUsableFrames(doc, doc, docW, docH, all);

    var strong = [];
    for (var i = 0; i < all.length; i++) {
        if (all[i].frameNamed || all[i].hasClipAbove || all[i].hasMask || all[i].isSO) {
            strong.push(all[i]);
        }
    }
    var chosen = (strong.length >= 1) ? strong : all;
    return rSortFramesVisual(chosen, docW);
}

function rSelectLayerIdsMulti(ids) {
    if (!ids || !ids.length) return false;
    try {
        var firstDesc = new ActionDescriptor();
        var firstRef = new ActionReference();
        firstRef.putIdentifier(charIDToTypeID("Lyr "), ids[0]);
        firstDesc.putReference(charIDToTypeID("null"), firstRef);
        firstDesc.putBoolean(charIDToTypeID("MkVs"), false);
        executeAction(charIDToTypeID("slct"), firstDesc, DialogModes.NO);

        for (var i = 1; i < ids.length; i++) {
            var addDesc = new ActionDescriptor();
            var addRef = new ActionReference();
            addRef.putIdentifier(charIDToTypeID("Lyr "), ids[i]);
            addDesc.putReference(charIDToTypeID("null"), addRef);
            addDesc.putEnumerated(
                stringIDToTypeID("selectionModifier"),
                stringIDToTypeID("selectionModifierType"),
                stringIDToTypeID("addToSelection")
            );
            addDesc.putBoolean(charIDToTypeID("MkVs"), false);
            executeAction(charIDToTypeID("slct"), addDesc, DialogModes.NO);
        }
        return true;
    } catch (e) {
        return false;
    }
}

function rGetClippedAbove(baseLayer) {
    var out = [];
    if (!baseLayer || !baseLayer.parent) return out;
    try {
        var arr = baseLayer.parent.layers;
        var pos = -1;
        for (var i = 0; i < arr.length; i++) {
            if (arr[i] === baseLayer) { pos = i; break; }
        }
        if (pos <= 0) return out;
        for (var j = pos - 1; j >= 0; j--) {
            if (arr[j].typename === "ArtLayer" && rIsClipped(arr[j])) {
                out.push(arr[j]);
            } else {
                break;
            }
        }
    } catch (e) {}
    return out;
}

function rCoverFit(doc, lyr, box) {
    doc.activeLayer = lyr;
    var pb = rGetBoundsPx(lyr);
    if (!pb || pb.w <= 0 || pb.h <= 0) return;
    var isPortrait = pb.h > pb.w * 1.05;
    var scale = Math.max(box.w / pb.w, box.h / pb.h) * 100.0 * 1.01;
    if (isFinite(scale) && scale > 0.1 && scale < 50000) {
        lyr.resize(scale, scale, AnchorPosition.MIDDLECENTER);
    }
    pb = rGetBoundsPx(lyr);
    var dx = box.cx - pb.cx;
    var dy = box.cy - pb.cy;
    // Head-safe top bias for portrait shots
    if (isPortrait && pb.h > box.h + 12) {
        dy = (box.t - pb.t) - (pb.h - box.h) * 0.22;
    }
    lyr.translate(new UnitValue(dx, "px"), new UnitValue(dy, "px"));
}

// ---------------------------------------------------------------------------
// REQUIRED PUBLIC REMOTE FUNCTIONS
// ---------------------------------------------------------------------------

function remoteOpenPSD(psdPath) {
    if (!psdPath) return { ok: false, error: "PSD path is empty." };
    var f = new File(String(psdPath).replace(/\\/g, "/"));
    if (!f.exists) return { ok: false, error: "PSD not found: " + psdPath };
    try {
        // Focus already-open matching doc instead of opening duplicates
        for (var i = 0; i < app.documents.length; i++) {
            try {
                if (app.documents[i].fullName && app.documents[i].fullName.fsName.toLowerCase() === f.fsName.toLowerCase()) {
                    app.activeDocument = app.documents[i];
                    app.bringToFront();
                    var ed = app.activeDocument;
                    return {
                        ok: true,
                        document: ed.name,
                        width_px: Math.round(ed.width.as("px")),
                        height_px: Math.round(ed.height.as("px")),
                        message: "Activated open " + ed.name
                    };
                }
            } catch (eCk) {}
        }
        var doc = app.open(f);
        app.bringToFront();
        return {
            ok: true,
            document: doc.name,
            width_px: Math.round(doc.width.as("px")),
            height_px: Math.round(doc.height.as("px")),
            message: "Opened " + doc.name
        };
    } catch (e) {
        return { ok: false, error: "Open PSD failed: " + (e.message || e) };
    }
}

function remoteShowLayersPanel() {
    try {
        app.bringToFront();
        try {
            app.runMenuItem(stringIDToTypeID("toggleLayersPanel"));
            return { ok: true, message: "Toggled Layers panel." };
        } catch (e1) {}
        try {
            var desc = new ActionDescriptor();
            var ref = new ActionReference();
            ref.putEnumerated(charIDToTypeID("Mn  "), charIDToTypeID("MnIt"), stringIDToTypeID("toggleLayers"));
            desc.putReference(charIDToTypeID("null"), ref);
            executeAction(charIDToTypeID("slct"), desc, DialogModes.NO);
            return { ok: true, message: "Layers panel toggled." };
        } catch (e2) {}
        return { ok: false, error: "Use F7 hotkey to toggle Layers panel." };
    } catch (e) {
        return { ok: false, error: String(e.message || e) };
    }
}

function remoteSelectMaskFrames(count) {
    if (!app.documents.length) {
        return { ok: false, error: "No open PSD document." };
    }
    var doc = app.activeDocument;
    var frames = rDetectFrames(doc);
    if (!frames.length) {
        return { ok: false, masks_found: 0, selected: 0, error: "No usable mask/Smart Object frames found." };
    }
    var want = Math.max(1, Number(count || frames.length));
    if (want > frames.length) want = frames.length;

    var ids = [];
    var names = [];
    for (var i = 0; i < want; i++) {
        if (frames[i].id >= 0) ids.push(frames[i].id);
        names.push(frames[i].name);
    }
    var okSel = ids.length ? rSelectLayerIdsMulti(ids) : false;
    if (!okSel && frames.length) {
        try { doc.activeLayer = frames[0].layer; okSel = true; } catch (eF) {}
    }
    try { app.refresh(); } catch (eR) {}
    return {
        ok: okSel,
        masks_found: frames.length,
        selected: want,
        names: names,
        message: "Selected " + want + "/" + frames.length + " frame(s)."
    };
}

function remoteFindPhotoByNumber(numbers, folderPath) {
    var out = [];
    if (!folderPath || !numbers || !numbers.length) {
        return { ok: false, found: out, error: "Folder or photo numbers missing." };
    }
    var fld = new Folder(String(folderPath).replace(/\\/g, "/"));
    if (!fld.exists) {
        return { ok: false, found: out, error: "Folder not found: " + folderPath };
    }
    var files = fld.getFiles(/\.(jpg|jpeg|png|tif|tiff)$/i);
    for (var n = 0; n < numbers.length; n++) {
        var target = String(numbers[n] || "").replace(/\D+/g, "");
        if (!target) continue;
        for (var i = 0; i < files.length; i++) {
            if (!(files[i] instanceof File)) continue;
            var stem = files[i].name.replace(/\.[^\.]+$/, "");
            var digits = stem.match(/\d+/g);
            if (digits && digits.length) {
                var last = digits[digits.length - 1];
                if (last === target || (last.length >= target.length && last.slice(-target.length) === target)) {
                    out.push(files[i].fsName);
                }
            }
        }
    }
    return { ok: out.length > 0, found: out, count: out.length };
}

function remotePlacePhotosIntoMasks(photoPaths) {
    if (!app.documents.length) {
        return { ok: false, error: "No open PSD document." };
    }
    if (!photoPaths || !photoPaths.length) {
        return { ok: false, error: "No photo paths supplied." };
    }
    var doc = app.activeDocument;
    var frames = rDetectFrames(doc);
    if (!frames.length) {
        return { ok: false, masks_found: 0, error: "No usable mask/frame layers detected." };
    }

    var prevDialogs = app.displayDialogs;
    var prevRuler = app.preferences.rulerUnits;
    app.displayDialogs = DialogModes.NO;
    app.preferences.rulerUnits = Units.PIXELS;

    var placedPaths = [];
    var failed = [];
    try {
        // Strict priority order: photo 1 -> frame 1, photo 2 -> frame 2, ...
        // If fewer photos than frames (e.g. 4 photos in 8-frame PSD), remaining frames stay untouched/empty!
        var count = Math.min(photoPaths.length, frames.length);
        for (var i = 0; i < count; i++) {
            var pf = new File(String(photoPaths[i]).replace(/\\/g, "/"));
            if (!pf.exists) {
                failed.push("Missing: " + rFileNameOnly(photoPaths[i]));
                continue;
            }
            var fr = frames[i];
            var oldClips = rGetClippedAbove(fr.layer);
            try {
                doc.activeLayer = fr.layer;
                var desc = new ActionDescriptor();
                desc.putPath(charIDToTypeID("null"), pf);
                desc.putEnumerated(charIDToTypeID("FTcs"), charIDToTypeID("QCSt"), charIDToTypeID("Qcsa"));
                executeAction(charIDToTypeID("Plc "), desc, DialogModes.NO);
                var placed = doc.activeLayer;
                if (!placed || placed === fr.layer) {
                    failed.push("Place failed on " + fr.name);
                    continue;
                }
                // Guarantee Smart Object even if Photoshop Place preference rasterizes
                try {
                    if (placed.kind !== LayerKind.SMARTOBJECT) {
                        executeAction(stringIDToTypeID("newPlacedLayer"), undefined, DialogModes.NO);
                        placed = doc.activeLayer;
                    }
                } catch (eSO) {}
                try { placed.move(fr.layer, ElementPlacement.PLACEBEFORE); } catch (eMv) {}
                doc.activeLayer = placed;
                if (!rIsClippedVerify(doc, placed)) {
                    try { executeAction(stringIDToTypeID("groupEvent"), undefined, DialogModes.NO); } catch (eG1) {}
                }
                if (!rIsClippedVerify(doc, placed)) {
                    try { placed.grouped = true; } catch (eG2) {}
                }
                if (!rIsClippedVerify(doc, placed)) {
                    try { placed.remove(); } catch (eRm) {}
                    failed.push("Clip failed on " + fr.name);
                    continue;
                }
                rCoverFit(doc, placed, fr.box);
                // Only remove old clipped photo AFTER new Smart Object succeeded!
                for (var c = 0; c < oldClips.length; c++) {
                    try {
                        if (oldClips[c] !== placed && (oldClips[c].kind === LayerKind.NORMAL || oldClips[c].kind === LayerKind.SMARTOBJECT)) {
                            oldClips[c].remove();
                        }
                    } catch (eOld) {}
                }
                placedPaths.push(String(photoPaths[i]));
            } catch (ePlc) {
                failed.push(rFileNameOnly(photoPaths[i]) + ": " + (ePlc.message || ePlc));
            }
        }
        try { app.refresh(); } catch (eRef) {}
    } finally {
        app.preferences.rulerUnits = prevRuler;
        app.displayDialogs = prevDialogs;
    }
    var remaining = Math.max(0, frames.length - placedPaths.length);
    return {
        ok: placedPaths.length > 0 && failed.length === 0,
        placed: placedPaths.length,
        wanted: photoPaths.length,
        masks_found: frames.length,
        remaining_empty: remaining,
        placed_paths: placedPaths,
        failed: failed,
        message: "Placed " + placedPaths.length + "/" + frames.length + " frame(s) in exact order (" + remaining + " left empty).",
        error: failed.join("; ")
    };
}

function remoteSubjectCutout() {
    if (!app.documents.length) {
        return { ok: false, error: "No open document in Photoshop." };
    }
    var doc = app.activeDocument;
    try {
        var lyr = doc.activeLayer;
        if (lyr.isBackgroundLayer) {
            lyr = lyr.duplicate();
            lyr.name = "Subject_Cutout";
            doc.activeLayer = lyr;
        }
        var selDesc = new ActionDescriptor();
        selDesc.putBoolean(stringIDToTypeID("sampleAllLayers"), false);
        executeAction(stringIDToTypeID("autoCutout"), selDesc, DialogModes.NO);

        var mDesc = new ActionDescriptor();
        mDesc.putClass(charIDToTypeID("Nw  "), charIDToTypeID("Chnl"));
        var mRef = new ActionReference();
        mRef.putEnumerated(charIDToTypeID("Chnl"), charIDToTypeID("Chnl"), charIDToTypeID("Msk "));
        mDesc.putReference(charIDToTypeID("At  "), mRef);
        mDesc.putEnumerated(charIDToTypeID("Usng"), charIDToTypeID("UsrM"), charIDToTypeID("RvlS"));
        executeAction(charIDToTypeID("Mk  "), mDesc, DialogModes.NO);

        try { doc.selection.deselect(); } catch (eD) {}
        try { app.refresh(); } catch (eR) {}
        return { ok: true, message: "Subject cutout applied with non-destructive layer mask." };
    } catch (e) {
        return { ok: false, error: "Subject cutout failed: " + (e.message || e) };
    }
}

function remoteSavePSD(outPath) {
    if (!app.documents.length) return { ok: false, error: "No open document." };
    var doc = app.activeDocument;
    try {
        if (outPath) {
            var f = new File(String(outPath).replace(/\\/g, "/"));
            if (f.parent && !f.parent.exists) f.parent.create();
            var opts = new PhotoshopSaveOptions();
            opts.layers = true;
            opts.embedColorProfile = true;
            doc.saveAs(f, opts, true, Extension.LOWERCASE);
            return { ok: f.exists, path: f.fsName, message: "Saved PSD: " + f.name };
        }
        doc.save();
        return { ok: true, path: doc.fullName ? doc.fullName.fsName : doc.name, message: "Saved " + doc.name };
    } catch (e) {
        return { ok: false, error: "Save PSD failed: " + (e.message || e) };
    }
}

function remoteExportJPG(outPath, quality) {
    if (!app.documents.length) return { ok: false, error: "No open document." };
    var doc = app.activeDocument;
    try {
        var target = outPath;
        if (!target) {
            var base = doc.fullName ? doc.fullName.fsName.replace(/\.(psd|psb)$/i, "") : (doc.path.fsName + "/" + doc.name.replace(/\.[^\.]+$/, ""));
            target = base + ".jpg";
        }
        var f = new File(String(target).replace(/\\/g, "/"));
        if (f.parent && !f.parent.exists) f.parent.create();
        var opts = new JPEGSaveOptions();
        opts.quality = Math.max(1, Math.min(12, Number(quality || 11)));
        opts.embedColorProfile = true;
        doc.saveAs(f, opts, true, Extension.LOWERCASE);
        return { ok: f.exists, path: f.fsName, message: "Exported JPG: " + f.name };
    } catch (e) {
        return { ok: false, error: "Export JPG failed: " + (e.message || e) };
    }
}

function remoteUndo() {
    if (!app.documents.length) return { ok: false, error: "No open document." };
    try {
        executeAction(charIDToTypeID("undo"), undefined, DialogModes.NO);
        try { app.refresh(); } catch (eR) {}
        return { ok: true, message: "Undo executed." };
    } catch (e) {
        return { ok: false, error: "Undo failed: " + (e.message || e) };
    }
}

function remoteGetDocumentStatus() {
    if (!app.documents.length) {
        return { ok: true, has_document: false, document: "", width_px: 0, height_px: 0, masks_found: 0 };
    }
    try {
        var doc = app.activeDocument;
        var frames = rDetectFrames(doc);
        return {
            ok: true,
            has_document: true,
            document: doc.name,
            width_px: Math.round(doc.width.as("px")),
            height_px: Math.round(doc.height.as("px")),
            masks_found: frames.length,
            layers_count: doc.layers.length
        };
    } catch (e) {
        return { ok: false, has_document: false, error: String(e.message || e) };
    }
}
