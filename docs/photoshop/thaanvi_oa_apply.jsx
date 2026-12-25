#target photoshop
/*
 * THAANVI Quick Bar — [A] APPLY First N Open Photos to Selected Mask Frames
 *
 * Fixed & Upgraded:
 *   1. ZERO "The command 'Delete' is not currently available." popups:
 *      Checks hasUserMask / hasVectorMask via executeActionGet BEFORE calling Delete!
 *   2. Guaranteed Smart Object + verified Clipping Mask on target frame.
 *   3. After successful apply & clipping:
 *      - Automatically closes the source image tab (SaveOptions.DONOTSAVECHANGES)
 *        so you never have to hit Ctrl+W -> No manually!
 *      - Automatically moves the used external image file (JPG/JPEG/PNG/TIF/TIFF/WEBP)
 *        into a "Finishing" subfolder inside its parent folder (reuses existing
 *        Finishing folder, or creates it if missing). Internal Smart Object .psb
 *        documents are closed cleanly without touching disk files.
 */
(function () {
    if (!app.documents.length) {
        alert("THAANVI [A]: Open your target PSD first and select mask/frame layer(s).");
        return;
    }
    var targetDoc = app.activeDocument;
    var IMAGE_EXT_RE = /\.(jpg|jpeg|png|tif|tiff|webp)$/i;

    function isClipped(lyr) {
        try { return Boolean(lyr && lyr.grouped === true); } catch (e) { return false; }
    }

    function hasUserMask(d, lyr) {
        try {
            if (d.activeLayer !== lyr) d.activeLayer = lyr;
            var ref = new ActionReference();
            ref.putProperty(charIDToTypeID("Prpr"), stringIDToTypeID("hasUserMask"));
            ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
            var desc = executeActionGet(ref);
            return desc.hasKey(stringIDToTypeID("hasUserMask")) ? desc.getBoolean(stringIDToTypeID("hasUserMask")) : false;
        } catch (e) {
            return false;
        }
    }

    function hasVectorMask(d, lyr) {
        try {
            if (d.activeLayer !== lyr) d.activeLayer = lyr;
            var ref = new ActionReference();
            ref.putProperty(charIDToTypeID("Prpr"), stringIDToTypeID("hasVectorMask"));
            ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
            var desc = executeActionGet(ref);
            return desc.hasKey(stringIDToTypeID("hasVectorMask")) ? desc.getBoolean(stringIDToTypeID("hasVectorMask")) : false;
        } catch (e) {
            return false;
        }
    }

    function getSelectedLayerIds() {
        var ids = [];
        try {
            var ref = new ActionReference();
            ref.putEnumerated(charIDToTypeID("Dcmn"), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
            var desc = executeActionGet(ref);
            if (desc.hasKey(stringIDToTypeID("targetLayersIDs"))) {
                var list = desc.getList(stringIDToTypeID("targetLayersIDs"));
                for (var i = 0; i < list.count; i++) {
                    ids.push(list.getReference(i).getIdentifier());
                }
            }
        } catch (e) {}
        return ids;
    }

    function selectById(doc, id) {
        var d = new ActionDescriptor();
        var r = new ActionReference();
        r.putIdentifier(charIDToTypeID("Lyr "), id);
        d.putReference(charIDToTypeID("null"), r);
        d.putBoolean(charIDToTypeID("MkVs"), false);
        executeAction(charIDToTypeID("slct"), d, DialogModes.NO);
        return doc.activeLayer;
    }

    function boxOf(lyr) {
        var b = lyr.bounds;
        var l = b[0].as("px"), t = b[1].as("px"), r = b[2].as("px"), bot = b[3].as("px");
        return {
            l: l, t: t, r: r, b: bot,
            w: Math.max(0, r - l),
            h: Math.max(0, bot - t),
            cx: (l + r) / 2.0,
            cy: (t + bot) / 2.0
        };
    }

    function findClippedAbove(base) {
        var out = [];
        if (!base || !base.parent) return out;
        try {
            var arr = base.parent.layers;
            for (var i = 0; i < arr.length; i++) {
                if (arr[i] === base) {
                    for (var j = i - 1; j >= 0; j--) {
                        if (arr[j].typename === "ArtLayer" && isClipped(arr[j])) out.push(arr[j]);
                        else break;
                    }
                    break;
                }
            }
        } catch (e) {}
        return out;
    }

    function releaseClipping(d, lyr) {
        try { d.activeLayer = lyr; } catch (e0) {}
        try {
            if (lyr.grouped === true) {
                var desc = new ActionDescriptor();
                var ref = new ActionReference();
                ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
                desc.putReference(charIDToTypeID("null"), ref);
                executeAction(charIDToTypeID("Ungr"), desc, DialogModes.NO);
            }
        } catch (e1) {}
        try { lyr.grouped = false; } catch (e2) {}
    }

    // FIX: Check mask existence FIRST — NEVER call Delete on a missing mask!
    function discardLayerMasks(d, lyr) {
        try {
            if (!lyr || lyr.isBackgroundLayer || lyr.allLocked) return;
            d.activeLayer = lyr;
        } catch (e0) {
            return;
        }
        if (hasUserMask(d, lyr)) {
            try {
                var refU = new ActionReference();
                refU.putEnumerated(charIDToTypeID("Chnl"), charIDToTypeID("Chnl"), charIDToTypeID("Msk "));
                var descU = new ActionDescriptor();
                descU.putReference(charIDToTypeID("null"), refU);
                descU.putBoolean(charIDToTypeID("Aply"), false);
                executeAction(charIDToTypeID("Dlt "), descU, DialogModes.NO);
            } catch (eU) {}
        }
        if (hasVectorMask(d, lyr)) {
            try {
                var refV = new ActionReference();
                refV.putEnumerated(charIDToTypeID("Path"), charIDToTypeID("Path"), stringIDToTypeID("vectorMask"));
                var descV = new ActionDescriptor();
                descV.putReference(charIDToTypeID("null"), refV);
                executeAction(charIDToTypeID("Dlt "), descV, DialogModes.NO);
            } catch (eV) {}
        }
    }

    function ensureSmartObjectAndClipped(d, lyr, maskLayer) {
        try { d.activeLayer = lyr; } catch (e0) {}
        // Convert plain pixel layer -> Smart Object BEFORE/WITH clipping mask intact
        try {
            if (lyr.kind !== LayerKind.SMARTOBJECT) {
                executeAction(stringIDToTypeID("newPlacedLayer"), undefined, DialogModes.NO);
                lyr = d.activeLayer;
            }
        } catch (eSO) {}
        try { lyr.move(maskLayer, ElementPlacement.PLACEBEFORE); } catch (eMv) {}
        try { d.activeLayer = lyr; } catch (e1) {}
        if (!isClipped(lyr)) {
            try { executeAction(stringIDToTypeID("groupEvent"), undefined, DialogModes.NO); } catch (eG1) {}
        }
        if (!isClipped(lyr)) {
            try { lyr.grouped = true; } catch (eG2) {}
        }
        return lyr;
    }

    function copyCleanLayerFromDoc(srcDoc, tgtDoc, maskLayer) {
        var placed = null;
        // Method 1: Duplicate single-layer source cleanly (multi-layer PSBs use Copy Merged below so no edits are lost!)
        if (srcDoc.layers.length === 1) {
            try {
                app.activeDocument = srcDoc;
                var srcLyr = srcDoc.activeLayer || srcDoc.layers[0];
                if (srcLyr && srcLyr.kind !== LayerKind.TEXT) {
                    placed = srcLyr.duplicate(maskLayer, ElementPlacement.PLACEBEFORE);
                    app.activeDocument = tgtDoc;
                    if (placed) {
                        try { if (placed.allLocked) placed.allLocked = false; } catch (eUL) {}
                        releaseClipping(tgtDoc, placed);
                        discardLayerMasks(tgtDoc, placed);
                        try { placed.visible = true; } catch (eV) {}
                        try { placed.opacity = 100; } catch (eOp) {}
                        try { placed.blendMode = BlendMode.NORMAL; } catch (eBm) {}
                        var chk = boxOf(placed);
                        if (chk.w > 10 && chk.h > 10) return placed;
                        try { placed.remove(); } catch (eRm) {}
                        placed = null;
                    }
                }
            } catch (eDup) {
                placed = null;
            }
        }

        // Method 2: Guaranteed Copy/Paste fallback (works for ANY PSB / multi-layer / Background source)
        try {
            app.activeDocument = srcDoc;
            srcDoc.selection.selectAll();
            if (srcDoc.layers.length > 1) srcDoc.selection.copy(true);
            else srcDoc.selection.copy();
            srcDoc.selection.deselect();

            app.activeDocument = tgtDoc;
            tgtDoc.activeLayer = maskLayer;
            placed = tgtDoc.paste();
            if (placed) {
                try { placed.move(maskLayer, ElementPlacement.PLACEBEFORE); } catch (eMv) {}
                releaseClipping(tgtDoc, placed);
                discardLayerMasks(tgtDoc, placed);
                var chk2 = boxOf(placed);
                if (chk2.w > 10 && chk2.h > 10) return placed;
            }
        } catch (ePst) {}
        return null;
    }

    function moveFileToFinishing(srcFile) {
        if (!srcFile || !srcFile.exists) return false;
        if (!IMAGE_EXT_RE.test(srcFile.name)) return false;
        try {
            var parentDir = srcFile.parent;
            if (!parentDir || !parentDir.exists) return false;
            var parentName = String(parentDir.name || "").toLowerCase();
            // Do not nest Finishing/Finishing if already inside Finishing!
            if (parentName === "finishing" || parentName === "finished") return false;

            var finFolder = new Folder(parentDir.fsName + "/Finishing");
            if (!finFolder.exists) {
                if (!finFolder.create()) return false;
            }

            var baseName = srcFile.name;
            var dotIdx = baseName.lastIndexOf(".");
            var stem = dotIdx > 0 ? baseName.substring(0, dotIdx) : baseName;
            var ext = dotIdx > 0 ? baseName.substring(dotIdx) : "";
            var destFile = new File(finFolder.fsName + "/" + baseName);
            var n = 1;
            while (destFile.exists && n < 500) {
                destFile = new File(finFolder.fsName + "/" + stem + "_" + n + ext);
                n++;
            }

            // Copy -> verify size -> remove original (safe across Windows file locks)
            if (srcFile.copy(destFile.fsName)) {
                if (destFile.exists && destFile.length === srcFile.length) {
                    try { srcFile.remove(); } catch (eRm) {}
                    return true;
                }
            }
        } catch (eMv) {}
        return false;
    }

    // Gather source open photo documents in exact [O] order (fallback: all open docs except targetDoc)
    var srcDocs = [];
    var savedIds = $.global.THAANVI_OA_DOC_IDS;
    if (savedIds && savedIds.length) {
        for (var s = 0; s < savedIds.length; s++) {
            for (var dIdx = 0; dIdx < app.documents.length; dIdx++) {
                var cand = app.documents[dIdx];
                if (cand.id === savedIds[s] && cand !== targetDoc) {
                    srcDocs.push(cand);
                    break;
                }
            }
        }
    }
    if (!srcDocs.length) {
        for (var d2 = 0; d2 < app.documents.length; d2++) {
            if (app.documents[d2] !== targetDoc) srcDocs.push(app.documents[d2]);
        }
    }
    if (!srcDocs.length) {
        alert("THAANVI [A]: No open photo documents found. Open photos or click [O] first.");
        return;
    }

    // Gather selected mask layers in targetDoc
    var ids = getSelectedLayerIds();
    var masks = [];
    if (ids.length > 0) {
        for (var i = 0; i < ids.length; i++) {
            try {
                var l = selectById(targetDoc, ids[i]);
                if (l && l.typename === "ArtLayer" && !l.isBackgroundLayer && !l.allLocked && l.kind !== LayerKind.TEXT) {
                    masks.push({ layer: l, box: boxOf(l) });
                }
            } catch (eM) {}
        }
    } else if (targetDoc.activeLayer && targetDoc.activeLayer.typename === "ArtLayer") {
        masks.push({ layer: targetDoc.activeLayer, box: boxOf(targetDoc.activeLayer) });
    }
    if (!masks.length) {
        alert("THAANVI [A]: Select mask/frame layer(s) in the target PSD Layers panel first.");
        return;
    }

    // Sort masks Left-Page -> Right-Page reading order
    var midX = targetDoc.width.as("px") / 2.0;
    masks.sort(function (a, b) {
        var pA = a.box.cx <= midX ? 0 : 1;
        var pB = b.box.cx <= midX ? 0 : 1;
        if (pA !== pB) return pA - pB;
        if (Math.abs(a.box.cy - b.box.cy) > 150) return a.box.cy - b.box.cy;
        return a.box.l - b.box.l;
    });

    var prevDialogs = app.displayDialogs;
    var prevRuler = app.preferences.rulerUnits;
    app.displayDialogs = DialogModes.NO;
    app.preferences.rulerUnits = Units.PIXELS;

    var count = Math.min(masks.length, srcDocs.length);
    var appliedDocsToClose = [];
    try {
        for (var k = 0; k < count; k++) {
            var m = masks[k];
            var sd = srcDocs[k];
            var srcDiskFile = null;
            try {
                if (sd.fullName && sd.fullName.exists && IMAGE_EXT_RE.test(sd.fullName.name)) {
                    srcDiskFile = new File(sd.fullName.fsName);
                }
            } catch (eFn) {
                srcDiskFile = null;
            }

            var oldClips = findClippedAbove(m.layer);
            var dup = copyCleanLayerFromDoc(sd, targetDoc, m.layer);
            if (!dup || dup === m.layer) continue;

            dup = ensureSmartObjectAndClipped(targetDoc, dup, m.layer);

            // Cover-fit proportionally inside mask (head-safe top-biased anchor for portraits)
            var pb = boxOf(dup);
            if (pb.w > 1 && pb.h > 1 && m.box.w > 1 && m.box.h > 1) {
                var isPortrait = pb.h > pb.w * 1.05;
                var scale = Math.max(m.box.w / pb.w, m.box.h / pb.h) * 100.0 * 1.01;
                if (isFinite(scale) && scale > 0.1 && scale < 50000) {
                    dup.resize(scale, scale, AnchorPosition.MIDDLECENTER);
                }
                pb = boxOf(dup);
                var dx = m.box.cx - pb.cx;
                var dy = m.box.cy - pb.cy;
                if (isPortrait && pb.h > m.box.h + 12) {
                    dy = (m.box.t - pb.t) - (pb.h - m.box.h) * 0.22;
                }
                dup.translate(new UnitValue(dx, "px"), new UnitValue(dy, "px"));
            }

            // Remove old sample photo ONLY after new Smart Object is non-empty & clipped
            if (isClipped(dup)) {
                for (var c = 0; c < oldClips.length; c++) {
                    try {
                        if (oldClips[c] !== dup && (oldClips[c].kind === LayerKind.NORMAL || oldClips[c].kind === LayerKind.SMARTOBJECT)) {
                            oldClips[c].remove();
                        }
                    } catch (eOld) {}
                }
                appliedDocsToClose.push({ doc: sd, file: srcDiskFile });
            }
        }

        // Auto-close applied source image tabs (NO save prompt!) and move external JPGs to Finishing\
        for (var q = 0; q < appliedDocsToClose.length; q++) {
            var item = appliedDocsToClose[q];
            try {
                if (item.doc && item.doc !== targetDoc) {
                    item.doc.close(SaveOptions.DONOTSAVECHANGES);
                }
            } catch (eCls) {}
            if (item.file) {
                moveFileToFinishing(item.file);
            }
        }

        // Reset saved [O] doc IDs so stale closed IDs are never reused
        $.global.THAANVI_OA_DOC_IDS = [];
        try { app.activeDocument = targetDoc; } catch (eAct) {}
        try { app.refresh(); } catch (eRf) {}
    } finally {
        app.preferences.rulerUnits = prevRuler;
        app.displayDialogs = prevDialogs;
    }
})();
