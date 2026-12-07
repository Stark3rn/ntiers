"""Génère charts/kibana/files/dashboards/wazuh.ndjson (objets Kibana, ids fixes).

Usage : python3 scripts/kibana-wazuh-dashboard.py charts/kibana/files/dashboards/wazuh.ndjson
Puis helmfile -f helmfiles/elk/kibana/helmfile.yaml apply (le sidecar réimporte).
"""
import json
import sys

DV = "riz-wazuh"  # data view créée par le sidecar (dataViews)
KUERY_ALL = ""


def search_source(query=KUERY_ALL, index=True):
    src = {"query": {"query": query, "language": "kuery"}, "filter": []}
    if index:
        src["indexRefName"] = "kibanaSavedObjectMeta.searchSourceJSON.index"
    return json.dumps(src)


def vis(id_, title, vis_state, query=KUERY_ALL, index=True):
    vis_state = dict(vis_state, title=title)
    return {
        "id": id_,
        "type": "visualization",
        "attributes": {
            "title": title,
            "description": "",
            "version": 1,
            "uiStateJSON": "{}",
            "visState": json.dumps(vis_state),
            "kibanaSavedObjectMeta": {"searchSourceJSON": search_source(query, index)},
        },
        "references": (
            [{"name": "kibanaSavedObjectMeta.searchSourceJSON.index", "type": "index-pattern", "id": DV}]
            if index else []
        ),
    }


def count(label):
    return {"id": "1", "enabled": True, "type": "count", "schema": "metric", "params": {"customLabel": label}}


def terms(id_, field, size, schema, label):
    return {
        "id": id_, "enabled": True, "type": "terms", "schema": schema,
        "params": {
            "field": field, "size": size, "order": "desc", "orderBy": "1",
            "otherBucket": False, "missingBucket": False, "customLabel": label,
        },
    }


def metric(label, color_ranges=None):
    return {
        "type": "metric",
        "aggs": [count(label)],
        "params": {
            "addTooltip": True, "addLegend": False, "type": "metric",
            "metric": {
                "percentageMode": False, "useRanges": bool(color_ranges),
                "colorSchema": "Green to Red",
                "metricColorMode": "Labels" if color_ranges else "None",
                "colorsRange": color_ranges or [{"from": 0, "to": 10000}],
                "labels": {"show": True}, "invertColors": False,
                "style": {"bgFill": "#000", "bgColor": False, "labelColor": False, "subText": "", "fontSize": 48},
            },
        },
    }


def pie(field, label, size=10):
    return {
        "type": "pie",
        "aggs": [count("Alertes"), terms("2", field, size, "segment", label)],
        "params": {
            "type": "pie", "addTooltip": True, "addLegend": True, "legendDisplay": "show", "legendPosition": "right",
            "isDonut": True, "distinctColors": True,
            "labels": {"show": False, "values": True, "last_level": True, "truncate": 100},
        },
    }


def table(buckets, per_page=10):
    return {
        "type": "table",
        "aggs": [count("Alertes")] + buckets,
        "params": {
            "perPage": per_page, "showPartialRows": False, "showMetricsAtAllLevels": False,
            "showTotal": False, "totalFunc": "sum", "percentageCol": "", "autoFitRowToContent": False,
        },
    }


LEVELS = {
    "id": "3", "enabled": True, "type": "range", "schema": "group",
    "params": {
        "field": "rule.level",
        "ranges": [
            {"from": 0, "to": 7, "label": "Faible (0-6)"},
            {"from": 7, "to": 12, "label": "Moyen (7-11)"},
            {"from": 12, "to": 16, "label": "Critique (12-15)"},
        ],
    },
}

TIMELINE = {
    "type": "histogram",
    "aggs": [
        count("Alertes"),
        {"id": "2", "enabled": True, "type": "date_histogram", "schema": "segment",
         "params": {"field": "@timestamp", "interval": "auto", "min_doc_count": 1,
                    "extended_bounds": {}, "customLabel": ""}},
        LEVELS,
    ],
    "params": {
        "type": "histogram", "addTooltip": True, "addTimeMarker": False,
        "legendPosition": "right", "times": [], "palette": {"type": "palette", "name": "default"},
        "categoryAxes": [{"id": "CategoryAxis-1", "type": "category", "position": "bottom", "show": True,
                          "style": {}, "scale": {"type": "linear"},
                          "labels": {"show": True, "filter": True, "truncate": 100}, "title": {}}],
        "valueAxes": [{"id": "ValueAxis-1", "name": "LeftAxis-1", "type": "value", "position": "left",
                       "show": True, "style": {}, "scale": {"type": "linear", "mode": "normal"},
                       "labels": {"show": True, "rotate": 0, "filter": False, "truncate": 100},
                       "title": {"text": "Alertes"}}],
        "seriesParams": [{"show": True, "type": "histogram", "mode": "stacked",
                          "data": {"label": "Alertes", "id": "1"}, "valueAxis": "ValueAxis-1",
                          "drawLinesBetweenPoints": True, "lineWidth": 2, "showCircles": True}],
        "grid": {"categoryLines": False},
        "labels": {"show": False},
        "thresholdLine": {"show": False, "value": 10, "width": 1, "style": "full", "color": "#E7664C"},
    },
}

MARKDOWN = {
    "type": "markdown",
    "aggs": [],
    "params": {
        "fontSize": 12, "openLinksInNewTab": False,
        "markdown": (
            "**Alertes Wazuh** (manager `wazuh-manager-0`, index `riz-wazuh-*`). "
            "Niveaux : **0-6** faible, **7-11** moyen, **12-15** critique. "
            "Cliquer sur une valeur (agent, règle, groupe) filtre tout le tableau de bord ; "
            "le détail brut est dans le panneau *Dernières alertes* ou dans Discover "
            "(data view *Alertes Wazuh*)."
        ),
    },
}

P = "riz-wazuh-"
objects = [
    vis(P + "intro", "Wazuh - À propos", MARKDOWN, index=False),
    vis(P + "total", "Wazuh - Alertes", metric("Alertes")),
    vis(P + "medium", "Wazuh - Alertes moyennes (7-11)", metric("Niveau 7 à 11"), "rule.level >= 7 and rule.level < 12"),
    vis(P + "critical", "Wazuh - Alertes critiques (12+)", metric("Niveau 12 et plus"), "rule.level >= 12"),
    vis(P + "agents-count", "Wazuh - Agents actifs", {
        "type": "metric",
        "aggs": [{"id": "1", "enabled": True, "type": "cardinality", "schema": "metric",
                  "params": {"field": "agent.name.keyword", "customLabel": "Agents ayant remonté une alerte"}}],
        "params": metric("")["params"],
    }),
    vis(P + "timeline", "Wazuh - Alertes dans le temps (par niveau)", TIMELINE),
    vis(P + "groups", "Wazuh - Groupes de règles", pie("rule.groups.keyword", "Groupe")),
    vis(P + "mitre", "Wazuh - Tactiques MITRE ATT&CK", pie("rule.mitre.tactic.keyword", "Tactique")),
    vis(P + "agents", "Wazuh - Alertes par agent", table([terms("2", "agent.name.keyword", 20, "bucket", "Agent")])),
    vis(P + "rules", "Wazuh - Règles les plus déclenchées", table([
        terms("2", "rule.id.keyword", 20, "bucket", "Règle"),
        terms("3", "rule.description.keyword", 1, "bucket", "Description"),
        {"id": "4", "enabled": True, "type": "max", "schema": "metric",
         "params": {"field": "rule.level", "customLabel": "Niveau"}},
    ])),
]

search = {
    "id": P + "latest",
    "type": "search",
    "attributes": {
        "title": "Wazuh - Dernières alertes",
        "description": "",
        "columns": ["rule.level", "agent.name", "rule.description", "location"],
        "sort": [["@timestamp", "desc"]],
        "kibanaSavedObjectMeta": {"searchSourceJSON": search_source()},
    },
    "references": [{"name": "kibanaSavedObjectMeta.searchSourceJSON.index", "type": "index-pattern", "id": DV}],
}

# Grille de 48 colonnes : (id, type, x, y, w, h)
LAYOUT = [
    (P + "intro", "visualization", 0, 0, 48, 5),
    (P + "total", "visualization", 0, 5, 12, 8),
    (P + "medium", "visualization", 12, 5, 12, 8),
    (P + "critical", "visualization", 24, 5, 12, 8),
    (P + "agents-count", "visualization", 36, 5, 12, 8),
    (P + "timeline", "visualization", 0, 13, 48, 14),
    (P + "groups", "visualization", 0, 27, 24, 14),
    (P + "mitre", "visualization", 24, 27, 24, 14),
    (P + "agents", "visualization", 0, 41, 18, 16),
    (P + "rules", "visualization", 18, 41, 30, 16),
    (P + "latest", "search", 0, 57, 48, 18),
]

panels, refs = [], []
for n, (id_, type_, x, y, w, h) in enumerate(LAYOUT):
    pid = str(n + 1)
    panels.append({
        "version": "8.15.3", "type": type_,
        "gridData": {"x": x, "y": y, "w": w, "h": h, "i": pid},
        "panelIndex": pid, "embeddableConfig": {"enhancements": {}},
        "panelRefName": f"panel_{pid}",
    })
    refs.append({"name": f"{pid}:panel_{pid}", "type": type_, "id": id_})

dashboard = {
    "id": P + "dashboard",
    "type": "dashboard",
    "attributes": {
        "title": "Wazuh - Alertes de sécurité",
        "description": "Alertes du manager Wazuh (riz-wazuh-*), créé automatiquement par le chart kibana.",
        "panelsJSON": json.dumps(panels),
        "optionsJSON": json.dumps({"useMargins": True, "syncColors": False, "syncCursor": True,
                                   "syncTooltips": False, "hidePanelTitles": False}),
        "timeRestore": True, "timeFrom": "now-24h", "timeTo": "now",
        "refreshInterval": {"pause": False, "value": 60000},
        "version": 1,
        "kibanaSavedObjectMeta": {"searchSourceJSON": search_source(index=False)},
    },
    "references": refs,
}

with open(sys.argv[1], "w") as f:
    for o in objects + [search, dashboard]:
        f.write(json.dumps(o, ensure_ascii=False) + "\n")
