#target photoshop
/*
 * THAANVI Quick Bar — [O] OPEN Smart Object (Exact Double-Click Behavior)
 *
 * Upgraded:
 *   1. Deduplicates strictly by REAL Photoshop layer ID (never opens 2 tabs for 1 photo).
 *   2. Safely skips locked layers to avoid Photoshop "not currently available" alerts.
 *   3. Converts plain pixel layer -> Smart Object in-place ONCE (preserving clipping mask)
 *      before calling placedLayerEditContents so Ctrl+S saves straight back into the mask!
 */
(function () {
    if (!app.documents.length) {
        alert("THAANVI [O]: Open a PSD first and select the mask/photo layer(s).");
        return;
    }
    var srcDoc = app.activeDocument;

    function isClipped(lyr) {
        try { return Boolean(lyr && lyr.grouped === true); } catch (e) { return false; }
    }

    function getLayerId(d, lyr) {
        try {
            var prev = d.activeLayer;
            if (prev !== lyr) d.activeLayer = lyr;
            var ref = new ActionReference();
            ref.putProperty(charIDToTypeID("Prpr"), charIDToTypeID("LyrI"));
            ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
            var desc = executeActionGet(ref);
            var id = desc.hasKey(charIDToTypeID("LyrI")) ? desc.getInteger(charIDToTypeID("LyrI")) : -1;
            if (prev !== lyr) d.activeLayer = prev;
            return id;
        } catch (e) {
            return -1;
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

    function findPhotoForSelected(lyr) {
        if (!lyr || lyr.typename !== "ArtLayer") return null;
        if (isClipped(lyr)) {
            if (lyr.kind === LayerKind.NORMAL || lyr.kind === LayerKind.SMARTOBJECT) return lyr;
            return null;
        }
        if (!lyr.parent) return null;
        try {
            var arr = lyr.parent.layers;
            for (var i = 0; i < arr.length; i++) {
                if (arr[i] === lyr) {
                    for (var j = i - 1; j >= 0; j--) {
                        var cand = arr[j];
                        if (cand.typename === "ArtLayer" && isClipped(cand)) {
                            if (cand.kind === LayerKind.NORMAL || cand.kind === LayerKind.SMARTOBJECT) {
                                return cand;
                            }
                        } else {
                            break;
                        }
                    }
                    break;
                }
            }
        } catch (e) {}
        return null;
    }

    function boundsCenter(lyr) {
        try {
            var b = lyr.bounds;
            return { cx: (b[0].as("px") + b[2].as("px")) / 2.0, cy: (b[1].as("px") + b[3].as("px")) / 2.0 };
        } catch (e) {
            return { cx: 0, cy: 0 };
        }
    }

    function openSmartObjectNative(d, lyr) {
        app.activeDocument = d;
        d.activeLayer = lyr;

        try {
            if (lyr.allLocked) return null;
        } catch (eLk) {}

        var wasClipped = isClipped(lyr);
        try {
            if (lyr.kind !== LayerKind.SMARTOBJECT) {
                executeAction(stringIDToTypeID("newPlacedLayer"), undefined, DialogModes.NO);
                lyr = d.activeLayer;
                if (wasClipped && !isClipped(lyr)) {
                    try { executeAction(stringIDToTypeID("groupEvent"), undefined, DialogModes.NO); } catch (eG) {}
                    try { if (!isClipped(lyr)) lyr.grouped = true; } catch (eG2) {}
                }
            }
        } catch (eSO) {}

        try {
            executeAction(stringIDToTypeID("placedLayerEditContents"), undefined, DialogModes.NO);
            var opened = app.activeDocument;
            if (opened && opened.id !== d.id) {
                return opened;
            }
        } catch (eEdit) {
            alert("THAANVI [O]: Could not open Smart Object:\n" + (eEdit.message || String(eEdit)));
        }
        return null;
    }

    var ids = getSelectedLayerIds();
    var layers = [];
    if (ids.length > 0) {
        for (var i = 0; i < ids.length; i++) {
            try { layers.push(selectById(srcDoc, ids[i])); } catch (eS) {}
        }
    } else if (srcDoc.activeLayer) {
        layers.push(srcDoc.activeLayer);
    }

    var photoItems = [];
    var seenLayerIds = {};
    for (var k = 0; k < layers.length; k++) {
        var ph = findPhotoForSelected(layers[k]);
        if (!ph) continue;
        var pid = getLayerId(srcDoc, ph);
        var key = pid >= 0 ? ("id_" + pid) : ("nm_" + ph.name + "_" + Math.round(boundsCenter(ph).cx) + "_" + Math.round(boundsCenter(ph).cy));
        if (seenLayerIds[key]) continue;
        seenLayerIds[key] = true;
        var c = boundsCenter(ph);
        photoItems.push({ layer: ph, layerId: pid, cx: c.cx, cy: c.cy });
    }

    if (!photoItems.length) {
        alert("THAANVI [O]: No photo found on the selected frame/layer(s).");
        return;
    }

    // Sort Left-Page -> Right-Page reading order
    var midX = srcDoc.width.as("px") / 2.0;
    photoItems.sort(function (a, b) {
        var pA = a.cx <= midX ? 0 : 1;
        var pB = b.cx <= midX ? 0 : 1;
        if (pA !== pB) return pA - pB;
        if (Math.abs(a.cy - b.cy) > 150) return a.cy - b.cy;
        return a.cx - b.cx;
    });

    var openedIds = [];
    var seenDocIds = {};
    var prevDialogs = app.displayDialogs;
    app.displayDialogs = DialogModes.NO;
    try {
        for (var m = 0; m < photoItems.length; m++) {
            app.activeDocument = srcDoc;
            var targetLyr = (photoItems[m].layerId >= 0) ? selectById(srcDoc, photoItems[m].layerId) : photoItems[m].layer;
            if (!targetLyr) continue;
            var openedDoc = openSmartObjectNative(srcDoc, targetLyr);
            if (openedDoc && !seenDocIds[openedDoc.id]) {
                seenDocIds[openedDoc.id] = true;
                openedIds.push(openedDoc.id);
            }
        }
        $.global.THAANVI_OA_DOC_IDS = openedIds;
    } finally {
        app.displayDialogs = prevDialogs;
    }
})();
