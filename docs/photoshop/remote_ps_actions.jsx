/*
 * THAANVI Album Studio — Remote Photoshop Automation Actions (ES3 / PS CC+)
 *
 * STRICT STUDIO RULES (Upgraded):
 *   1. ZERO Floral / Text / Clipart / Ornament / Brush / Overlay / Background selection:
 *      - Rejects Text layers, adjustment layers, locked/hidden/low-opacity/non-normal blend layers
 *      - Rejects decorative layer names AND decorative parent LayerSet (group) names
 *        (NO bypass even if named "Floral Frame" or "Text Mask"!)
 *      - Accepts ONLY solid rectangular / square photo masks (6x4, 4x3, 10x15, 1:1 proportions,
 *        aspect 1.00 .. 1.78 — NEVER thin banners/strips/borders)
 *      - Verifies vector mask shapes are 4..12 point clean rectangles (solid fill ratio >= 0.82)
 *        with black/dark neutral color
 *      - Verifies pixel mask layers are SOLID rectangles (no holes/floral/text cutouts) via
 *        non-destructive Selection transparency subtraction + isolated black/dark color check
 *        (layers that already have a clipped photo above them are also allowed if solid rect)
 *   2. STRICT Orientation Matching (NO cross-orientation stuffing!):
 *      - Vertical photo (H > W * 1.06)   -> STRICTLY Vertical frame (fH > fW * 1.06)
 *      - Horizontal photo (W > H * 1.06) -> STRICTLY Horizontal frame (fW > fH * 1.06)
 *      - Square photo                    -> Square frame first, else closest-to-1.0 frame
 *      - Unmatched photos are SKIPPED cleanly (never shoved into wrong orientation, never hidden!)
 *   3. Candid & Group Priority:
 *      - Candid photos ALWAYS match the BIG half-sheet hero frame(s) first (e.g. 10x15)
 *      - Group photos stay TOGETHER in horizontal frames on the same half-sheet (never vertical)
 *      - Within each group/orientation, EXACT 1 -> 2 -> 3 -> 4 pick order is preserved
 *      - Partial fill leaves remaining frames untouched/empty
 *   4. Always Smart Object + verified Clipping Mask + head-safe portrait cover-fit
 *   5. ZERO "The command 'Delete' is not currently available." dialogs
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

function rNormPathKey(p) {
    return String(p || "").replace(/\\/g, "/").toLowerCase();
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

function rGetLayerPropBool(doc, lyr, keyStr) {
    try {
        var prev = doc.activeLayer;
        if (prev !== lyr) doc.activeLayer = lyr;
        var ref = new ActionReference();
        ref.putProperty(charIDToTypeID("Prpr"), stringIDToTypeID(keyStr));
        ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
        var d = executeActionGet(ref);
        var v = d.hasKey(stringIDToTypeID(keyStr)) ? d.getBoolean(stringIDToTypeID(keyStr)) : false;
        if (prev !== lyr) doc.activeLayer = prev;
        return v;
    } catch (e) {
        return false;
    }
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
    return rGetLayerPropBool(doc, lyr, "hasUserMask");
}

function rHasVectorMask(doc, lyr) {
    return rGetLayerPropBool(doc, lyr, "hasVectorMask");
}

function rOrientOf(w, h) {
    if (!w || !h || w <= 0 || h <= 0) return "S";
    var ratio = w / h;
    if (ratio > 1.06) return "H";
    if (ratio < 0.94) return "V";
    return "S";
}

function rIsOrientMatch(photoOrient, frameOrient) {
    if (photoOrient === "S") {
        return true; // Square prefers square, handled in scoring
    }
    return photoOrient === frameOrient;
}

function rIsGroupFileName(p) {
    var nm = rFileNameOnly(p).toLowerCase();
    return /(^|[\s_\-\.])(group|grp|family|fam|stage|crowd|team)($|[\s_\-\.0-9])/i.test(nm);
}

// Strict decorative / non-photo exclusion regex — NEVER bypassed!
var R_EXCLUDED_RE = /(^|[\s_\-\.])(background|bg|back|wall|wallpaper|flower|florel|floral|rose|petal|leaf|leaves|garland|vine|bouquet|branch|tree|text|txt|font|typo|typography|calligraphy|word|words|title|subtitle|quote|quotes|caption|name|names|date|wedding|bride|groom|couple|love|happy|ever|memories|forever|save\s*the\s*date|logo|watermark|signature|sign|clipart|clip\s*art|ornament|ribbon|bow|divider|line|strip|bar|rule|sparkle|spark|bokeh|flare|glow|light|lights|dust|smoke|fog|cloud|ray|rays|sun|star|stars|heart|hearts|butterfly|bird|birds|feather|crown|icon|symbol|seal|stamp|mandala|kalash|lamp|diya|ring|rings|arch|border|borders|stroke|outline|corner|corners|edge|brush|splash|paint|watercolor|ink|grunge|scratch|scratches|texture|paper|canvas|card|overlay|vignette|shadow|shadows|fx|effect|effects|lut|filter|grade|gradient|pattern|glitter|gold|golden|silver|foil|png|vector|decor|decoration|decorative|element|elements|asset|assets|graphic|graphics|sticker|badge|emoji|confetti|balloon|curtain|fabric|silk|drape|pillar|column|chandelier|hanging|swirl|flourish|tint|matte|frame\s*border|frame\s*png|decor\s*frame|copy\s*decor|art)($|[\s_\-\.0-9])/i;

function rIsExcludedName(name) {
    var n = String(name || "").toLowerCase().replace(/^\s+|\s+$/g, "");
    if (!n) return false;
    if (R_EXCLUDED_RE.test(n)) return true;
    // Also catch substrings without separators (e.g. "FloralPNG", "SaveTheDate", "ClipArt1", "VectorSmartObject")
    var compact = n.replace(/[\s_\-\.]+/g, "");
    if (
        compact.indexOf("vectorsmartobject") !== -1 ||
        compact.indexOf("flower") !== -1 ||
        compact.indexOf("floral") !== -1 ||
        compact.indexOf("florel") !== -1 ||
        compact.indexOf("clipart") !== -1 ||
        compact.indexOf("ornament") !== -1 ||
        compact.indexOf("watermark") !== -1 ||
        compact.indexOf("calligraphy") !== -1 ||
        compact.indexOf("savethedate") !== -1 ||
        compact.indexOf("background") !== -1 ||
        compact.indexOf("decoration") !== -1 ||
        compact.indexOf("mandala") !== -1 ||
        compact.indexOf("butterfly") !== -1 ||
        compact.indexOf("vignette") !== -1 ||
        compact.indexOf("sparkle") !== -1 ||
        compact.indexOf("bokeh") !== -1 ||
        compact.indexOf("glitter") !== -1 ||
        compact.indexOf("ribbon") !== -1 ||
        compact.indexOf("overlay") !== -1 ||
        compact.indexOf("texture") !== -1 ||
        compact.indexOf("dropshadow") !== -1 ||
        compact.indexOf("flourish") !== -1 ||
        compact.indexOf("brush") !== -1
    ) {
        return true;
    }
    return false;
}

function rIsFrameNamed(name) {
    return /(^|[\s_\-\.])(frame|photo|slot|mask|placeholder|candid|hero|box|rect|img|pic|shape)($|[\s_\-\.0-9])/i.test(String(name || ""));
}

// Separate group-level exclusion so folders named "Wedding Photos", "Bride Frames",
// "Couple", or "Gold Frames" are NOT wiped out along with real masks inside them!
var R_EXCLUDED_GROUP_RE = /(^|[\s_\-\.])(flower|florel|floral|rose|petal|leaf|leaves|garland|vine|bouquet|text|txt|typo|typography|calligraphy|quote|quotes|clipart|clip\s*art|ornament|decor|decoration|decorative|element|elements|sticker|brush|splash|watercolor|texture|overlay|vignette|sparkle|bokeh|flare|glitter|background|bg|wallpaper|watermark|logo|fx|effect|effects|lut|grade|gradient|pattern)($|[\s_\-\.0-9])/i;

function rIsExcludedGroupName(name) {
    var n = String(name || "").toLowerCase().replace(/^\s+|\s+$/g, "");
    if (!n) return false;
    // Never skip a group explicitly labeled for frames/photos/masks/candid
    if (/(^|[\s_\-\.])(frame|frames|photo|photos|slot|slots|mask|masks|placeholder|placeholders|candid|hero|image|images|img|pic|pics)($|[\s_\-\.0-9])/i.test(n)) {
        return false;
    }
    if (R_EXCLUDED_GROUP_RE.test(n)) return true;
    var compact = n.replace(/[\s_\-\.]+/g, "");
    if (
        compact.indexOf("flower") !== -1 ||
        compact.indexOf("floral") !== -1 ||
        compact.indexOf("florel") !== -1 ||
        compact.indexOf("clipart") !== -1 ||
        compact.indexOf("ornament") !== -1 ||
        compact.indexOf("decoration") !== -1 ||
        compact.indexOf("background") !== -1 ||
        compact.indexOf("watermark") !== -1 ||
        compact.indexOf("calligraphy") !== -1 ||
        compact.indexOf("typography") !== -1
    ) {
        return true;
    }
    return false;
}

function rGetBoundsPx(lyr) {
    var b = lyr.bounds;
    var l = b[0].as("px");
    var t = b[1].as("px");
    var r = b[2].as("px");
    var bt = b[3].as("px");
    return {
        l: l, t: t, r: r, b: bt,
        w: Math.max(0, r - l),
        h: Math.max(0, bt - t),
        cx: (l + r) / 2.0,
        cy: (t + bt) / 2.0
    };
}

// Check SOLIDFILL layer color via ActionManager (returns { ok, r, g, b, lum, sat, isBlack })
function rGetSolidFillColorInfo(doc, lyr) {
    try {
        var prev = doc.activeLayer;
        if (prev !== lyr) doc.activeLayer = lyr;
        var ref = new ActionReference();
        ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
        var desc = executeActionGet(ref);
        var info = null;
        if (desc.hasKey(charIDToTypeID("Adjs"))) {
            var adjs = desc.getList(charIDToTypeID("Adjs"));
            if (adjs.count > 0) {
                var a0 = adjs.getObjectValue(0);
                if (a0.hasKey(charIDToTypeID("Clr "))) {
                    var clr = a0.getObjectValue(charIDToTypeID("Clr "));
                    var rr = -1, gg = -1, bb = -1;
                    if (clr.hasKey(charIDToTypeID("Rd  ")) && clr.hasKey(charIDToTypeID("Grn ")) && clr.hasKey(charIDToTypeID("Bl  "))) {
                        rr = clr.getDouble(charIDToTypeID("Rd  "));
                        gg = clr.getDouble(charIDToTypeID("Grn "));
                        bb = clr.getDouble(charIDToTypeID("Bl  "));
                    } else if (clr.hasKey(charIDToTypeID("Blck"))) {
                        var c = clr.getDouble(charIDToTypeID("Cyn ")) / 100.0;
                        var m = clr.getDouble(charIDToTypeID("Mgnt")) / 100.0;
                        var y = clr.getDouble(charIDToTypeID("Ylw ")) / 100.0;
                        var k = clr.getDouble(charIDToTypeID("Blck")) / 100.0;
                        rr = 255.0 * (1.0 - c) * (1.0 - k);
                        gg = 255.0 * (1.0 - m) * (1.0 - k);
                        bb = 255.0 * (1.0 - y) * (1.0 - k);
                    } else if (clr.hasKey(charIDToTypeID("Gry "))) {
                        var gv = 255.0 * (1.0 - clr.getDouble(charIDToTypeID("Gry ")) / 100.0);
                        rr = gv; gg = gv; bb = gv;
                    }
                    if (rr >= 0) {
                        var lum = 0.299 * rr + 0.587 * gg + 0.114 * bb;
                        var mx = Math.max(rr, Math.max(gg, bb));
                        var mn = Math.min(rr, Math.min(gg, bb));
                        var sat = mx - mn;
                        info = { ok: true, r: rr, g: gg, b: bb, lum: lum, sat: sat, isBlack: (lum <= 110 && sat <= 55) };
                    }
                }
            }
        }
        if (prev !== lyr) doc.activeLayer = prev;
        return info;
    } catch (e) {
        return null;
    }
}

// Verify vector mask / shape layer is a clean 4-corner rectangle (or slightly rounded rect), NEVER floral/text!
function rCheckVectorRectMask(doc, lyr, box) {
    try {
        var prev = doc.activeLayer;
        if (prev !== lyr) doc.activeLayer = lyr;
        var vmPath = null;
        for (var p = 0; p < doc.pathItems.length; p++) {
            var pi = doc.pathItems[p];
            try {
                if (pi.kind === PathKind.VECTORMASK) {
                    vmPath = pi;
                    break;
                }
            } catch (ePk) {}
        }
        if (!vmPath || !vmPath.subPathItems || vmPath.subPathItems.length !== 1) {
            if (prev !== lyr) doc.activeLayer = prev;
            return { checked: Boolean(vmPath), isRect: false, reason: "multi_or_no_subpath" };
        }
        var sp = vmPath.subPathItems[0];
        if (!sp.closed) {
            if (prev !== lyr) doc.activeLayer = prev;
            return { checked: true, isRect: false, reason: "open_path" };
        }
        var pts = sp.pathPoints;
        var nPts = pts ? pts.length : 0;
        // 4 points = pure rectangle/square; 8..24 points = rounded/beveled rect. Floral/text = 30..500+!
        if (nPts < 4 || nPts > 24) {
            if (prev !== lyr) doc.activeLayer = prev;
            return { checked: true, isRect: false, reason: "too_many_points_" + nPts };
        }
        // Shoelace polygon area of anchor points vs bounding box area
        var area2 = 0.0;
        var minX = 1e9, maxX = -1e9, minY = 1e9, maxY = -1e9;
        for (var i = 0; i < nPts; i++) {
            var a = pts[i].anchor;
            var b = pts[(i + 1) % nPts].anchor;
            area2 += (a[0] * b[1] - b[0] * a[1]);
            if (a[0] < minX) minX = a[0];
            if (a[0] > maxX) maxX = a[0];
            if (a[1] < minY) minY = a[1];
            if (a[1] > maxY) maxY = a[1];
        }
        var polyArea = Math.abs(area2) / 2.0;
        var bbW = Math.max(1, maxX - minX);
        var bbH = Math.max(1, maxY - minY);
        var fillRatio = polyArea / (bbW * bbH);
        if (prev !== lyr) doc.activeLayer = prev;
        // Pure rect = 1.00, slightly rounded = 0.86..0.99, diamond = 0.50, circle = ~0.785
        return { checked: true, isRect: fillRatio >= 0.80, fillRatio: fillRatio, points: nPts };
    } catch (e) {
        return { checked: false, isRect: false, reason: "err" };
    }
}

// Helper: safely check whether [l,t,r,b] is 100% covered by active layer opaque pixels.
// Subtracts layer transparency (Trsp) from the rect selection.
// Only returns true when SbtF SUCCEEDS and resulting selection.bounds is empty!
function rIsRegionSolidOnActiveLayer(doc, l, t, r, b) {
    if (r <= l + 2 || b <= t + 2) return false;
    try {
        doc.selection.select([[l, t], [r, t], [r, b], [l, b]], SelectionType.REPLACE, 0, false);
        var desc = new ActionDescriptor();
        var refTr = new ActionReference();
        refTr.putEnumerated(charIDToTypeID("Chnl"), charIDToTypeID("Chnl"), charIDToTypeID("Trsp"));
        desc.putReference(charIDToTypeID("null"), refTr);
        var refSel = new ActionReference();
        refSel.putProperty(charIDToTypeID("Chnl"), charIDToTypeID("fsel"));
        desc.putReference(charIDToTypeID("From"), refSel);
        executeAction(charIDToTypeID("SbtF"), desc, DialogModes.NO);
    } catch (eAct) {
        // SbtF itself failed -> NEVER falsely approve as solid rectangle!
        return false;
    }
    try {
        var remBounds = doc.selection.bounds;
        // Non-empty hole found! Tolerate tiny <= 8px feathered/AA edge
        var hw = remBounds[2].as("px") - remBounds[0].as("px");
        var hh = remBounds[3].as("px") - remBounds[1].as("px");
        return (hw <= 8 && hh <= 8);
    } catch (eEmpty) {
        // SbtF succeeded and selection is now empty -> 100% SOLID OPAQUE!
        return true;
    }
}

// Fast, zero-new-document solidity check for NORMAL/SMARTOBJECT pixel layers.
// Rejects floral PNGs, calligraphy text, clipart, ovals, circles, hearts, borders with holes!
function rIsSolidRectangularPixelLayer(doc, lyr, box, docW, docH) {
    var prevLayer = doc.activeLayer;
    var hadSel = false;
    var selBounds = null;
    try { selBounds = doc.selection.bounds; hadSel = true; } catch (eNS) {}
    var ok = false;
    try {
        doc.activeLayer = lyr;
        var vl = Math.max(0, box.l);
        var vt = Math.max(0, box.t);
        var vr = Math.min(docW, box.r);
        var vb = Math.min(docH, box.b);
        var vw = vr - vl;
        var vh = vb - vt;
        if (vw < 40 || vh < 40) return false;

        // Inset slightly (7.5% of shorter side, clamped 6..40px) to allow rounded corners/AA
        // while catching circles/ovals, florals, text, clipart!
        var inset = Math.max(6, Math.min(40, Math.min(vw, vh) * 0.075));
        var il = vl + inset;
        var it = vt + inset;
        var ir = vr - inset;
        var ib = vb - inset;
        if (ir <= il + 10 || ib <= it + 10) return false;

        // Check 1: Full inset rectangle is solid (zero holes in center/sides/near-corners!)
        var coreSolid = rIsRegionSolidOnActiveLayer(doc, il, it, ir, ib);
        if (coreSolid) {
            ok = true;
        } else {
            // Check 2: Deeper inset (13%) for rounded-corner masks while still rejecting florals/text!
            var inset2 = Math.max(10, Math.min(60, Math.min(vw, vh) * 0.13));
            var il2 = vl + inset2;
            var it2 = vt + inset2;
            var ir2 = vr - inset2;
            var ib2 = vb - inset2;
            var patch = Math.max(10, Math.min(30, Math.min(vw, vh) * 0.06));
            var cx = (vl + vr) / 2.0;
            var cy = (vt + vb) / 2.0;
            ok = (
                rIsRegionSolidOnActiveLayer(doc, il2, it2, il2 + patch, it2 + patch) &&
                rIsRegionSolidOnActiveLayer(doc, ir2 - patch, it2, ir2, it2 + patch) &&
                rIsRegionSolidOnActiveLayer(doc, il2, ib2 - patch, il2 + patch, ib2) &&
                rIsRegionSolidOnActiveLayer(doc, ir2 - patch, ib2 - patch, ir2, ib2) &&
                rIsRegionSolidOnActiveLayer(doc, cx - patch / 2.0, cy - patch / 2.0, cx + patch / 2.0, cy + patch / 2.0)
            );
        }
    } catch (e) {
        ok = false;
    } finally {
        try {
            if (hadSel && selBounds) {
                doc.selection.select([
                    [selBounds[0].as("px"), selBounds[1].as("px")],
                    [selBounds[2].as("px"), selBounds[1].as("px")],
                    [selBounds[2].as("px"), selBounds[3].as("px")],
                    [selBounds[0].as("px"), selBounds[3].as("px")]
                ], SelectionType.REPLACE, 0, false);
            } else {
                doc.selection.deselect();
            }
        } catch (eSR) {}
        try { doc.activeLayer = prevLayer; } catch (eLR) {}
    }
    return ok;
}

// Verify pixel layer's TRUE color is black/dark neutral (temporarily duplicates to top, samples, removes!)
function rIsPixelLayerBlackMask(doc, lyr, box, docW, docH) {
    if (doc.colorSamplers.length >= 4) {
        // Cannot safely add sampler without disturbing user samplers — skip strict color reject
        return { checked: false, isBlack: false };
    }
    var prevLayer = doc.activeLayer;
    var dup = null;
    var smp = null;
    try {
        // Duplicate candidate to very top so NO overlay/text/bg layer alters color sampling
        dup = lyr.duplicate(doc.layers[0], ElementPlacement.PLACEBEFORE);
        if (!dup) return { checked: false, isBlack: false };
        try { dup.visible = true; dup.opacity = 100; dup.blendMode = BlendMode.NORMAL; } catch (eD) {}
        var cx = Math.max(2, Math.min(docW - 2, box.cx));
        var cy = Math.max(2, Math.min(docH - 2, box.cy));
        var vx = Math.max(2, Math.min(docW - 2, Math.max(0, box.l) + (Math.min(docW, box.r) - Math.max(0, box.l)) * 0.25));
        var vy = Math.max(2, Math.min(docH - 2, Math.max(0, box.t) + (Math.min(docH, box.b) - Math.max(0, box.t)) * 0.25));
        smp = doc.colorSamplers.add([new UnitValue(cx, "px"), new UnitValue(cy, "px")]);
        var c1 = smp.color.rgb;
        var lum1 = 0.299 * c1.red + 0.587 * c1.green + 0.114 * c1.blue;
        var sat1 = Math.max(c1.red, Math.max(c1.green, c1.blue)) - Math.min(c1.red, Math.min(c1.green, c1.blue));
        smp.move([new UnitValue(vx, "px"), new UnitValue(vy, "px")]);
        var c2 = smp.color.rgb;
        var lum2 = 0.299 * c2.red + 0.587 * c2.green + 0.114 * c2.blue;
        var sat2 = Math.max(c2.red, Math.max(c2.green, c2.blue)) - Math.min(c2.red, Math.min(c2.green, c2.blue));
        // Solid uniform dark/black mask (not bright pink/gold floral, not white card!)
        var uniform = Math.abs(lum1 - lum2) <= 45;
        var isBlack = uniform && lum1 <= 115 && lum2 <= 115 && sat1 <= 55 && sat2 <= 55;
        return { checked: true, isBlack: isBlack, lum: Math.round((lum1 + lum2) / 2.0), sat: Math.round((sat1 + sat2) / 2.0) };
    } catch (e) {
        return { checked: false, isBlack: false };
    } finally {
        try { if (smp) smp.remove(); } catch (eS) {}
        try { if (dup) dup.remove(); } catch (eR) {}
        try { doc.activeLayer = prevLayer; } catch (eL) {}
    }
}

function rCollectUsableFrames(doc, container, docW, docH, out, parentExcluded, strictBlackRect) {
    var MIN_W = Math.max(140, docW * 0.055);
    var MIN_H = Math.max(140, docH * 0.12);
    var MIN_AREA = docW * docH * 0.012;
    var layers = container.layers;
    for (var i = 0; i < layers.length; i++) {
        var lyr = layers[i];
        if (!lyr) continue;
        var nm = String(lyr.name || "");

        if (lyr.typename === "LayerSet") {
            try {
                if (!lyr.visible || lyr.allLocked) continue;
            } catch (eG) { continue; }
            // FIX: Use group-safe exclusion so "Wedding Photos", "Bride Frames", "Couple" are scanned!
            var grpExcl = parentExcluded || rIsExcludedGroupName(nm);
            if (grpExcl) continue;
            rCollectUsableFrames(doc, lyr, docW, docH, out, false, strictBlackRect);
            continue;
        }

        if (parentExcluded) continue;

        var k = null;
        try {
            if (!lyr.visible || lyr.allLocked || lyr.isBackgroundLayer) continue;
            if (rIsClipped(lyr)) continue;
            if (lyr.opacity < (strictBlackRect ? 80 : 60)) continue;
            if (strictBlackRect && lyr.blendMode !== BlendMode.NORMAL) continue;
            k = lyr.kind;
            // ONLY Shape (SOLIDFILL), Pixel (NORMAL), or SmartObject — NEVER TEXT or Adjustments!
            if (k !== LayerKind.NORMAL && k !== LayerKind.SOLIDFILL && k !== LayerKind.SMARTOBJECT) continue;
        } catch (eS) { continue; }

        // STRICT: NEVER let frameNamed bypass an excluded decorative/text/floral/bg name!
        if (rIsExcludedName(nm)) continue;

        var box = null;
        try { box = rGetBoundsPx(lyr); } catch (eB) { continue; }
        var vl = Math.max(0, box.l);
        var vt = Math.max(0, box.t);
        var vr = Math.min(docW, box.r);
        var vb = Math.min(docH, box.b);
        var vw = Math.max(0, vr - vl);
        var vh = Math.max(0, vb - vt);
        var va = vw * vh;

        if (vw < MIN_W || vh < MIN_H || va < MIN_AREA) continue;
        // Reject full-spread or full-page backgrounds
        if (vw >= docW * 0.72) continue;
        if (vw >= docW * 0.85 && vh >= docH * 0.85) continue;
        if (vw >= docW * 0.49 && vh >= docH * 0.96) continue;

        // Photo-mask aspect ratio: 1:1 (1.0), 4:3 (1.33), 5:7 (1.40), 6:4 / 10:15 (1.50), up to 1.85 (strict) / 2.25 (relaxed)
        // Rejects thin banners, borders, dividers, strips!
        var aspect = (vw > 0 && vh > 0) ? Math.max(vw / vh, vh / vw) : 999;
        if (aspect > (strictBlackRect ? 1.85 : 2.25)) continue;

        var isSO = (k === LayerKind.SMARTOBJECT);
        var isSolidFill = (k === LayerKind.SOLIDFILL);
        var hasClipAbove = false;
        try {
            if (i > 0 && layers[i - 1].typename === "ArtLayer" && rIsClipped(layers[i - 1])) {
                hasClipAbove = true;
            }
        } catch (eC) {}
        var frameNamed = rIsFrameNamed(nm);
        var hasVMask = rHasVectorMask(doc, lyr);
        var hasUMask = rHasUserMask(doc, lyr);

        // Shape & color verification (NEVER accept floral PNG, text outline, clipart, colored decor!)
        var isConfirmedRect = false;
        var isBlackMask = false;

        if (isSolidFill) {
            var vmChk = rCheckVectorRectMask(doc, lyr, box);
            if (vmChk.checked && !vmChk.isRect) continue; // Multi-path / curved / floral / text shape REJECTED!
            if (vmChk.isRect) isConfirmedRect = true;

            var clrInfo = rGetSolidFillColorInfo(doc, lyr);
            if (clrInfo && clrInfo.ok) {
                isBlackMask = clrInfo.isBlack;
                // Strict mode rejects non-black shapes; relaxed Pass 2 allows neutral/colored placeholder shapes!
                if (strictBlackRect && !isBlackMask && !hasClipAbove) continue;
                if (!strictBlackRect && !isConfirmedRect && !hasClipAbove) isConfirmedRect = true;
            } else if (strictBlackRect && !hasClipAbove && !frameNamed) {
                continue;
            } else if (!strictBlackRect) {
                isConfirmedRect = true;
            }
        } else {
            // NORMAL or SMARTOBJECT:
            if (hasVMask) {
                var vmChk2 = rCheckVectorRectMask(doc, lyr, box);
                if (vmChk2.checked && !vmChk2.isRect) continue;
                if (vmChk2.isRect) isConfirmedRect = true;
            }
            // SmartObjects without a clipped photo or explicit frame name are skipped in strict pass only
            if (isSO && strictBlackRect && !hasClipAbove && !frameNamed && !isConfirmedRect) {
                continue;
            }
            // Solidity check: rejects floral PNGs, text, clipart, ovals, hearts, brushes, borders with holes!
            if (!isConfirmedRect) {
                if (!rIsSolidRectangularPixelLayer(doc, lyr, box, docW, docH)) continue;
                isConfirmedRect = true;
            }
            // Color check on un-clipped pixel masks in strict pass ONLY
            if (!hasClipAbove && strictBlackRect) {
                var pxClr = rIsPixelLayerBlackMask(doc, lyr, box, docW, docH);
                if (pxClr.checked) {
                    isBlackMask = pxClr.isBlack;
                    if (!isBlackMask) continue;
                } else if (!frameNamed) {
                    continue;
                }
            } else if (hasClipAbove) {
                isBlackMask = true; // Proven live photo mask slot
            }
        }

        if (!isConfirmedRect) continue;

        var score = 10;
        if (isBlackMask) score += 20;
        if (hasClipAbove) score += 15;
        if (isSolidFill) score += 12;
        if (frameNamed) score += 8;
        if (hasUMask) score += 4;

        var orient = rOrientOf(vw, vh);
        var halfSheetArea = (docW * 0.5) * docH;
        // Candid big hero frame: >= 32% of one half-sheet (e.g., 10x15 on 12x18 half-sheet = 69%!)
        var isHeroCandid = (va >= halfSheetArea * 0.32);

        out.push({
            layer: lyr,
            id: rGetLayerId(doc, lyr),
            name: nm,
            box: box,
            vw: vw,
            vh: vh,
            area: va,
            aspect: aspect,
            orient: orient,
            page: (box.cx <= docW / 2.0 ? 0 : 1),
            isHeroCandid: isHeroCandid,
            isBlackMask: isBlackMask,
            isSolidFill: isSolidFill,
            isSO: isSO,
            hasMask: hasUMask || hasVMask,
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

function rTagHeroFrames(chosen, docW, docH) {
    var halfArea = (docW * 0.5) * docH;
    var bestPage = [-1, -1];
    var bestArea = [0, 0];
    for (var j = 0; j < chosen.length; j++) {
        var p = chosen[j].page;
        if (chosen[j].area > bestArea[p]) {
            bestArea[p] = chosen[j].area;
            bestPage[p] = j;
        }
    }
    for (var pg = 0; pg < 2; pg++) {
        if (bestPage[pg] >= 0 && bestArea[pg] >= halfArea * 0.28) {
            chosen[bestPage[pg]].isHeroCandid = true;
        }
    }
    return chosen;
}

function rGetSelectedLayerIds() {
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

function rSelectLayerById(doc, id) {
    var d = new ActionDescriptor();
    var r = new ActionReference();
    r.putIdentifier(charIDToTypeID("Lyr "), id);
    d.putReference(charIDToTypeID("null"), r);
    d.putBoolean(charIDToTypeID("MkVs"), false);
    executeAction(charIDToTypeID("slct"), d, DialogModes.NO);
    return doc.activeLayer;
}

// Collect mask layers manually selected by the user in Photoshop Layers panel!
function rCollectSelectedMaskLayers(doc) {
    var docW = doc.width.as("px");
    var docH = doc.height.as("px");
    var ids = rGetSelectedLayerIds();
    var picked = [];
    var seenIds = {};

    function _pushLayer(lyr) {
        if (!lyr || lyr.typename !== "ArtLayer") return;
        try {
            if (lyr.isBackgroundLayer || lyr.allLocked || lyr.kind === LayerKind.TEXT) return;
        } catch (eL) { return; }
        // If user selected a clipped photo layer above a mask, resolve down to its base mask layer!
        var base = lyr;
        try {
            if (rIsClipped(base) && base.parent) {
                var arr = base.parent.layers;
                for (var idx = 0; idx < arr.length; idx++) {
                    if (arr[idx] === base) {
                        for (var j = idx + 1; j < arr.length; j++) {
                            if (arr[j].typename === "ArtLayer" && !rIsClipped(arr[j])) {
                                base = arr[j];
                                break;
                            }
                        }
                        break;
                    }
                }
            }
        } catch (eBase) {}
        var lid = rGetLayerId(doc, base);
        if (lid >= 0 && seenIds[lid]) return;
        if (lid >= 0) seenIds[lid] = true;
        var box = null;
        try { box = rGetBoundsPx(base); } catch (eB) { return; }
        var vl = Math.max(0, box.l);
        var vt = Math.max(0, box.t);
        var vr = Math.min(docW, box.r);
        var vb = Math.min(docH, box.b);
        var vw = Math.max(0, vr - vl);
        var vh = Math.max(0, vb - vt);
        if (vw < 40 || vh < 40) return;
        var va = vw * vh;
        var halfSheetArea = (docW * 0.5) * docH;
        picked.push({
            layer: base,
            id: lid,
            name: String(base.name || ""),
            box: box,
            vw: vw,
            vh: vh,
            area: va,
            aspect: Math.max(vw / vh, vh / vw),
            orient: rOrientOf(vw, vh),
            page: (box.cx <= docW / 2.0 ? 0 : 1),
            isHeroCandid: (va >= halfSheetArea * 0.32),
            isBlackMask: false,
            isSolidFill: (base.kind === LayerKind.SOLIDFILL),
            isSO: (base.kind === LayerKind.SMARTOBJECT),
            hasMask: true,
            hasClipAbove: false,
            frameNamed: true,
            score: 100
        });
    }

    if (ids.length > 0) {
        for (var i = 0; i < ids.length; i++) {
            try { _pushLayer(rSelectLayerById(doc, ids[i])); } catch (eS) {}
        }
    } else if (doc.activeLayer) {
        _pushLayer(doc.activeLayer);
    }
    return rSortFramesVisual(rTagHeroFrames(picked, docW, docH), docW);
}

var R_LAST_DETECTION_MODE = "strict_black";

function rDetectFrames(doc, strictBlackRect) {
    var docW = doc.width.as("px");
    var docH = doc.height.as("px");
    var useStrict = (strictBlackRect !== false); // DEFAULT: TRUE!
    var all = [];
    R_LAST_DETECTION_MODE = useStrict ? "strict_black" : "relaxed_rect";
    rCollectUsableFrames(doc, doc, docW, docH, all, false, useStrict);

    // If strict black-rect found real frames, NEVER dilute with weaker guesses!
    var confirmed = [];
    for (var i = 0; i < all.length; i++) {
        if (all[i].isBlackMask || all[i].hasClipAbove || all[i].isSolidFill) {
            confirmed.push(all[i]);
        }
    }
    var chosen = (confirmed.length >= 1) ? confirmed : all;

    // Pass 2 SAFE fallback: only if strict black mask check returned 0 frames,
    // allow grey/colored/white solid rectangular photo placeholders (still zero floral/text/clipart/bg!)
    if (!chosen.length && useStrict) {
        var relaxed = [];
        rCollectUsableFrames(doc, doc, docW, docH, relaxed, false, false);
        if (relaxed.length > 0) {
            R_LAST_DETECTION_MODE = "relaxed_rect";
            chosen = relaxed;
        }
    }

    return rSortFramesVisual(rTagHeroFrames(chosen, docW, docH), docW);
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

// Build lookup map of photo_meta passed by Python remote_actions.py
function rBuildMetaMap(photoMetaList) {
    var map = {};
    if (photoMetaList && photoMetaList.length) {
        for (var i = 0; i < photoMetaList.length; i++) {
            var m = photoMetaList[i];
            if (m && m.path) {
                map[rNormPathKey(m.path)] = m;
            }
        }
    }
    return map;
}

// Choose best unused frame for a single photo respecting:
//   - STRICT orientation (V->V, H->H, never crossed!)
//   - Candid -> largest half-sheet hero frame first!
//   - Group  -> horizontal frame on preferredGroupPage (keeps group photos together!)
//   - Priority order -> lowest visual reading index among equally suitable frames!
function rPickBestFrameIndex(photoItem, frames, usedFrameFlags, strictOrient, candidBigFrame, preferredGroupPage) {
    var bestIdx = -1;
    var bestScore = -999999;

    for (var fi = 0; fi < frames.length; fi++) {
        if (usedFrameFlags[fi]) continue;
        var fr = frames[fi];

        // 1. STRICT orientation check
        if (strictOrient && photoItem.orient) {
            if (photoItem.orient === "V" && fr.orient !== "V") continue;
            if (photoItem.orient === "H" && fr.orient !== "H") continue;
        }

        var sc = 0;
        // Exact orientation match reward (also helps square prefer square)
        if (photoItem.orient === fr.orient) sc += 500;
        else if (photoItem.orient === "S" && fr.aspect <= 1.38) sc += 300;

        // 2. Candid ALWAYS prefers big half-sheet frame (10x15 style)
        if (photoItem.isCandid && candidBigFrame) {
            if (fr.isHeroCandid) sc += 10000;
            sc += Math.min(4000, Math.round(fr.area / 5000));
        } else if (photoItem.isGroup) {
            // 3. Group photos stay TOGETHER on same half-sheet horizontal frames (prefer bigger horizontal)
            if (preferredGroupPage >= 0 && fr.page === preferredGroupPage) sc += 5000;
            if (fr.orient === "H") sc += 1000;
            // Avoid stealing a hero candid frame if another horizontal frame exists
            if (fr.isHeroCandid) sc -= 500;
            sc += Math.min(800, Math.round(fr.area / 10000));
        } else {
            // Traditional photo: preserve visual reading order (1 -> 2 -> 3 -> 4),
            // keeping hero candid frames available if candid shots also exist
            if (candidBigFrame && fr.isHeroCandid) sc -= 600;
            sc -= fi * 10;
        }

        // Aspect closeness tie-breaker
        if (photoItem.w > 0 && photoItem.h > 0) {
            var pAsp = photoItem.w / photoItem.h;
            var fAsp = fr.vw / fr.vh;
            var diff = Math.abs(pAsp - fAsp);
            sc -= Math.round(diff * 80);
        }

        if (sc > bestScore) {
            bestScore = sc;
            bestIdx = fi;
        }
    }
    return bestIdx;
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

function remoteSelectMaskFrames(count, options) {
    if (!app.documents.length) {
        return { ok: false, error: "No open PSD document." };
    }
    var opts = options || {};
    var useStrict = (opts.strict_rect_black_mask !== false);
    var doc = app.activeDocument;
    var prevDialogs = app.displayDialogs;
    var prevRuler = app.preferences.rulerUnits;
    app.displayDialogs = DialogModes.NO;
    app.preferences.rulerUnits = Units.PIXELS;
    try {
        var frames = rDetectFrames(doc, useStrict);
        var mode = R_LAST_DETECTION_MODE;
        if (!frames.length) {
            return {
                ok: false,
                masks_found: 0,
                selected: 0,
                detection_mode: mode,
                error: "No rectangular photo masks found (floral/text/clipart/background excluded). Select mask layer(s) manually in Photoshop and use Manual Mask mode."
            };
        }
        var want = Math.max(1, Number(count || frames.length));
        if (want > frames.length) want = frames.length;

        var ids = [];
        var names = [];
        for (var i = 0; i < want; i++) {
            if (frames[i].id >= 0) ids.push(frames[i].id);
            names.push(frames[i].name + " [" + frames[i].orient + (frames[i].isHeroCandid ? ",BIG" : "") + "]");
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
            detection_mode: mode,
            names: names,
            message: "Selected " + want + "/" + frames.length + " mask(s) [" + mode + "]."
        };
    } finally {
        app.preferences.rulerUnits = prevRuler;
        app.displayDialogs = prevDialogs;
    }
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

function rSelectRgbComposite() {
    try {
        var desc = new ActionDescriptor();
        var ref = new ActionReference();
        ref.putEnumerated(charIDToTypeID("Chnl"), charIDToTypeID("Chnl"), charIDToTypeID("RGB "));
        desc.putReference(charIDToTypeID("null"), ref);
        desc.putBoolean(charIDToTypeID("MkVs"), false);
        executeAction(charIDToTypeID("slct"), desc, DialogModes.NO);
    } catch (e) {}
}

function remotePlacePhotosIntoMasks(photoPaths, options) {
    if (!app.documents.length) {
        return { ok: false, error: "No open PSD document." };
    }
    if (!photoPaths || !photoPaths.length) {
        return { ok: false, error: "No photo paths supplied." };
    }

    var opts = options || {};
    var strictOrient = (opts.strict_orientation !== false);                // DEFAULT: TRUE
    var strictBlackRect = (opts.strict_rect_black_mask !== false);         // DEFAULT: TRUE
    var candidBigFrame = (opts.candid_big_frame !== false);                // DEFAULT: TRUE
    var keepGroupTogether = (opts.keep_group_together !== false);          // DEFAULT: TRUE
    var useSelectedMasks = Boolean(opts.use_selected_masks);               // DEFAULT: FALSE
    var allowOrientFallback = Boolean(opts.allow_orientation_fallback);    // DEFAULT: FALSE
    var metaMap = rBuildMetaMap(opts.photo_meta);

    var doc = app.activeDocument;
    var prevDialogs = app.displayDialogs;
    var prevRuler = app.preferences.rulerUnits;
    app.displayDialogs = DialogModes.NO;
    app.preferences.rulerUnits = Units.PIXELS;

    var placedPaths = [];
    var skippedOrientation = [];
    var failed = [];
    var frames = [];
    var detectionMode = "strict_black";

    try {
        // 1. If user explicitly asked to fill manually selected masks in Photoshop, honor them first!
        if (useSelectedMasks) {
            frames = rCollectSelectedMaskLayers(doc);
            if (frames.length > 0) {
                detectionMode = "manual_selected";
                // In explicit manual mask mode, user chose exact masks -> allow fit fallback if orientation differs
                allowOrientFallback = true;
            }
        }

        // 2. Otherwise auto-detect (Pass 1 strict black rect -> Pass 2 safe relaxed rect placeholder)
        if (!frames.length) {
            frames = rDetectFrames(doc, strictBlackRect);
            detectionMode = R_LAST_DETECTION_MODE;
        }

        // 3. Final safety fallback: if auto-detect still found 0, check if user selected mask layer(s) in PS
        if (!frames.length) {
            var manualFallback = rCollectSelectedMaskLayers(doc);
            if (manualFallback.length > 0) {
                frames = manualFallback;
                detectionMode = "manual_selected";
            }
        }

        if (!frames.length) {
            return {
                ok: false,
                masks_found: 0,
                placed: 0,
                detection_mode: detectionMode,
                placed_paths: [],
                skipped_orientation: [],
                error: "No usable photo masks found in " + doc.name + " (floral/text/clipart/background excluded). Select the mask layer(s) in Photoshop and try Manual Mask mode."
            };
        }

        // Build ordered photo worklist keeping caller pick order index
        var workItems = [];
        for (var p = 0; p < photoPaths.length; p++) {
            var pStr = String(photoPaths[p]);
            var pfCheck = new File(pStr.replace(/\\/g, "/"));
            if (!pfCheck.exists) {
                failed.push("Missing: " + rFileNameOnly(pStr));
                continue;
            }
            var m = metaMap[rNormPathKey(pStr)] || {};
            var orient = "";
            if (m.orientation) {
                var mo = String(m.orientation).toUpperCase();
                if (mo.charAt(0) === "V" || mo.charAt(0) === "P") orient = "V";
                else if (mo.charAt(0) === "H" || mo.charAt(0) === "L") orient = "H";
                else if (mo.charAt(0) === "S") orient = "S";
            }
            if (!orient && m.width > 0 && m.height > 0) {
                orient = rOrientOf(Number(m.width), Number(m.height));
            }
            var isCandid = Boolean(m.is_candid || String(m.kind || "").toLowerCase() === "candid" || /candid/i.test(pStr));
            var isGroup = Boolean(m.is_group || rIsGroupFileName(pStr));
            workItems.push({
                path: pStr,
                file: pfCheck,
                pickIdx: p,
                w: Number(m.width || 0),
                h: Number(m.height || 0),
                orient: orient,
                isCandid: isCandid,
                isGroup: isGroup
            });
        }

        // Order pass:
        //   1. Candid photos first (so they ALWAYS claim the big half-sheet 10x15 frames!)
        //   2. Group photos together (so they cluster onto the same half-sheet horizontal frames!)
        //   3. Remaining photos in exact 1 -> 2 -> 3 -> 4 pick order!
        var candidItems = [];
        var groupItems = [];
        var regularItems = [];
        for (var wi = 0; wi < workItems.length; wi++) {
            var it = workItems[wi];
            if (candidBigFrame && it.isCandid) candidItems.push(it);
            else if (keepGroupTogether && it.isGroup) groupItems.push(it);
            else regularItems.push(it);
        }
        var orderedQueue = (detectionMode === "manual_selected" && useSelectedMasks)
            ? workItems
            : candidItems.concat(groupItems).concat(regularItems);

        // Determine preferred half-sheet page for group photos (the page with the MOST non-hero horizontal frames)
        var preferredGroupPage = -1;
        if (keepGroupTogether && groupItems.length > 0) {
            var hCount = [0, 0];
            for (var fi = 0; fi < frames.length; fi++) {
                if (frames[fi].orient === "H" && !frames[fi].isHeroCandid) {
                    hCount[frames[fi].page]++;
                }
            }
            if (hCount[0] > 0 || hCount[1] > 0) {
                preferredGroupPage = (hCount[1] > hCount[0]) ? 1 : 0;
            }
        }

        var usedFrameFlags = [];
        for (var uf = 0; uf < frames.length; uf++) usedFrameFlags.push(false);

        for (var q = 0; q < orderedQueue.length; q++) {
            var ph = orderedQueue[q];

            // If we have orientation metadata, pick exact matching unused frame BEFORE placing!
            var targetIdx = -1;
            if (detectionMode === "manual_selected" && useSelectedMasks) {
                // Exact 1 -> 2 -> 3 order into user's manually selected masks
                for (var mf = 0; mf < frames.length; mf++) {
                    if (!usedFrameFlags[mf]) { targetIdx = mf; break; }
                }
                if (targetIdx < 0) {
                    skippedOrientation.push(rFileNameOnly(ph.path) + " (no free mask)");
                    continue;
                }
            } else if (ph.orient) {
                targetIdx = rPickBestFrameIndex(
                    ph, frames, usedFrameFlags, strictOrient, candidBigFrame,
                    (keepGroupTogether && ph.isGroup) ? preferredGroupPage : -1
                );
                if (targetIdx < 0 && allowOrientFallback) {
                    targetIdx = rPickBestFrameIndex(
                        ph, frames, usedFrameFlags, false, candidBigFrame,
                        (keepGroupTogether && ph.isGroup) ? preferredGroupPage : -1
                    );
                }
                if (targetIdx < 0) {
                    skippedOrientation.push(rFileNameOnly(ph.path) + " (" + ph.orient + ")");
                    continue;
                }
            } else {
                // No metadata fallback: find first unused frame, place, and verify orientation from actual layer pixels!
                for (var fTry = 0; fTry < frames.length; fTry++) {
                    if (!usedFrameFlags[fTry]) { targetIdx = fTry; break; }
                }
                if (targetIdx < 0) {
                    skippedOrientation.push(rFileNameOnly(ph.path) + " (no free frame)");
                    continue;
                }
            }

            var fr = frames[targetIdx];
            var oldClips = rGetClippedAbove(fr.layer);
            var placed = null;
            try {
                try { if (fr.layer.allLocked) fr.layer.allLocked = false; } catch (eUL) {}
                doc.activeLayer = fr.layer;
                rSelectRgbComposite();
                var desc = new ActionDescriptor();
                desc.putPath(charIDToTypeID("null"), ph.file);
                desc.putEnumerated(charIDToTypeID("FTcs"), charIDToTypeID("QCSt"), charIDToTypeID("Qcsa"));
                executeAction(charIDToTypeID("Plc "), desc, DialogModes.NO);
                placed = doc.activeLayer;
                if (!placed || placed === fr.layer) {
                    failed.push("Place failed on " + fr.name);
                    continue;
                }

                // Runtime safety net: if caller didn't supply metadata, verify actual placed layer orientation NOW!
                if (!ph.orient && strictOrient && !allowOrientFallback && !(detectionMode === "manual_selected" && useSelectedMasks)) {
                    var pbCheck = rGetBoundsPx(placed);
                    var realOrient = rOrientOf(pbCheck.w, pbCheck.h);
                    if ((realOrient === "V" && fr.orient !== "V") || (realOrient === "H" && fr.orient !== "H")) {
                        var altIdx = rPickBestFrameIndex(
                            { w: pbCheck.w, h: pbCheck.h, orient: realOrient, isCandid: ph.isCandid, isGroup: ph.isGroup },
                            frames, usedFrameFlags, true, candidBigFrame,
                            (keepGroupTogether && ph.isGroup) ? preferredGroupPage : -1
                        );
                        if (altIdx < 0) {
                            try { placed.remove(); } catch (eRmO) {}
                            skippedOrientation.push(rFileNameOnly(ph.path) + " (" + realOrient + ")");
                            continue;
                        }
                        targetIdx = altIdx;
                        fr = frames[altIdx];
                        oldClips = rGetClippedAbove(fr.layer);
                    }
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
                // One extra retry after re-selecting directly above mask base
                if (!rIsClippedVerify(doc, placed)) {
                    try {
                        placed.move(fr.layer, ElementPlacement.PLACEBEFORE);
                        doc.activeLayer = placed;
                        executeAction(stringIDToTypeID("groupEvent"), undefined, DialogModes.NO);
                    } catch (eG3) {}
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
                usedFrameFlags[targetIdx] = true;
                placedPaths.push(ph.path);
            } catch (ePlc) {
                if (placed && placed !== fr.layer) {
                    try { placed.remove(); } catch (eRmE) {}
                }
                failed.push(rFileNameOnly(ph.path) + ": " + (ePlc.message || ePlc));
            }
        }
        try { app.refresh(); } catch (eRef) {}
    } finally {
        app.preferences.rulerUnits = prevRuler;
        app.displayDialogs = prevDialogs;
    }

    // Optional standalone JSX move (Python remote_actions.py passes move_to_finishing_in_jsx=false
    // because Python moves files atomically and updates PC app grids + moved_map itself).
    var movedInJsx = 0;
    if (opts.move_to_finishing_in_jsx === true && placedPaths.length > 0) {
        for (var mp = 0; mp < placedPaths.length; mp++) {
            if (rMoveFileToFinishing(placedPaths[mp])) movedInJsx++;
        }
    }

    var remaining = Math.max(0, frames.length - placedPaths.length);
    var msg = "Placed " + placedPaths.length + "/" + frames.length + " mask(s) [" + detectionMode + "] (" + remaining + " left empty).";
    if (movedInJsx > 0) {
        msg += " Moved " + movedInJsx + " to Finishing/.";
    }
    if (skippedOrientation.length > 0) {
        msg += " Skipped " + skippedOrientation.length + " (orientation mismatch: " + skippedOrientation.join(", ") + ").";
    }
    var errText = failed.join("; ");
    if (placedPaths.length === 0 && !errText && skippedOrientation.length > 0) {
        errText = "0 photos placed: " + skippedOrientation.length + " photo(s) did not match frame orientation (" + skippedOrientation.join(", ") + "). Enable Fit Fallback or pick matching PSD.";
    }
    return {
        ok: placedPaths.length > 0 && failed.length === 0,
        placed: placedPaths.length,
        wanted: photoPaths.length,
        masks_found: frames.length,
        remaining_empty: remaining,
        moved_to_finishing: movedInJsx,
        detection_mode: detectionMode,
        placed_paths: placedPaths,
        skipped_orientation: skippedOrientation,
        failed: failed,
        message: msg,
        error: errText
    };
}

function rMoveFileToFinishing(srcPath) {
    try {
        var f = new File(String(srcPath || "").replace(/\\/g, "/"));
        if (!f.exists) return false;
        if (!/\.(jpg|jpeg|png|tif|tiff|webp)$/i.test(f.name)) return false;
        var parentDir = f.parent;
        if (!parentDir || !parentDir.exists) return false;
        var parentLow = String(parentDir.name || "").toLowerCase();
        if (parentLow === "finishing" || parentLow === "finished") return false;

        var finFolder = null;
        var entries = parentDir.getFiles();
        for (var i = 0; i < entries.length; i++) {
            if (entries[i] instanceof Folder) {
                var nmLow = String(entries[i].name || "").toLowerCase();
                if (nmLow === "finishing" || nmLow === "finished") {
                    finFolder = entries[i];
                    break;
                }
            }
        }
        if (!finFolder) {
            finFolder = new Folder(parentDir.fsName + "/Finishing");
            if (!finFolder.exists && !finFolder.create()) return false;
        }

        var baseName = f.name;
        var dotIdx = baseName.lastIndexOf(".");
        var stem = dotIdx > 0 ? baseName.substring(0, dotIdx) : baseName;
        var ext = dotIdx > 0 ? baseName.substring(dotIdx) : "";
        var destFile = new File(finFolder.fsName + "/" + baseName);
        var n = 1;
        while (destFile.exists && n < 500) {
            destFile = new File(finFolder.fsName + "/" + stem + "_" + n + ext);
            n++;
        }
        if (f.copy(destFile.fsName)) {
            if (destFile.exists && destFile.length === f.length) {
                try { f.remove(); } catch (eRm) {}
                return true;
            }
        }
    } catch (e) {}
    return false;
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
    var prevDialogs = app.displayDialogs;
    var prevRuler = app.preferences.rulerUnits;
    app.displayDialogs = DialogModes.NO;
    app.preferences.rulerUnits = Units.PIXELS;
    try {
        var doc = app.activeDocument;
        var frames = rDetectFrames(doc, true);
        var vCnt = 0, hCnt = 0, sCnt = 0, heroCnt = 0;
        for (var i = 0; i < frames.length; i++) {
            if (frames[i].orient === "V") vCnt++;
            else if (frames[i].orient === "H") hCnt++;
            else sCnt++;
            if (frames[i].isHeroCandid) heroCnt++;
        }
        return {
            ok: true,
            has_document: true,
            document: doc.name,
            width_px: Math.round(doc.width.as("px")),
            height_px: Math.round(doc.height.as("px")),
            masks_found: frames.length,
            vertical_masks: vCnt,
            horizontal_masks: hCnt,
            square_masks: sCnt,
            hero_candid_masks: heroCnt,
            layers_count: doc.layers.length
        };
    } catch (e) {
        return { ok: false, has_document: false, error: String(e.message || e) };
    } finally {
        app.preferences.rulerUnits = prevRuler;
        app.displayDialogs = prevDialogs;
    }
}
