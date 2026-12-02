import pytest

from pbi_promote.units import SelectorError, classify_paths, discover_units, find_items, resolve_selector


def test_classify_paths_splits_units_teams_and_platform():
    cs = classify_paths(
        [
            "src/data-visualization/claims-summary/Claims Summary.Report/definition.pbir",
            "src/data-visualization/executive-kpis/Executive KPIs.SemanticModel/definition/model.tmdl",
            "src/data-visualization/README.md",
            "src/README.md",
            ".github/workflows/deploy.yml",
            "config/teams.json",
        ]
    )
    assert cs.units == {"data-visualization/claims-summary", "data-visualization/executive-kpis"}
    assert cs.teams == {"data-visualization"}
    assert cs.team_level_paths == ["src/data-visualization/README.md"]
    assert cs.platform_paths == ["src/README.md", ".github/workflows/deploy.yml", "config/teams.json"]


def test_classify_handles_windows_separators():
    cs = classify_paths(["src\\data-science\\member-engagement\\x.json"])
    assert cs.units == {"data-science/member-engagement"}


def test_discover_units_and_items(sample_root):
    units = discover_units(sample_root)
    assert sorted(units) == [
        "data-science/member-engagement",
        "data-visualization/claims-summary",
        "data-visualization/executive-kpis",
    ]
    names = [p.name for p in find_items(units["data-visualization/executive-kpis"])]
    assert names == ["Executive KPIs - Overview.Report", "Executive KPIs - Trends.Report", "Executive KPIs.SemanticModel"]


def test_selector_single_wildcard_and_dedup(sample_root):
    units = discover_units(sample_root)
    assert resolve_selector("data-visualization/claims-summary", units) == ["data-visualization/claims-summary"]
    assert resolve_selector("data-visualization/*, data-visualization/claims-summary", units) == [
        "data-visualization/claims-summary",
        "data-visualization/executive-kpis",
    ]
    assert resolve_selector("data-science/*;data-visualization/executive-kpis", units) == [
        "data-science/member-engagement",
        "data-visualization/executive-kpis",
    ]


@pytest.mark.parametrize(
    "selector, message",
    [
        ("", "No units"),
        ("data-visualization", "Invalid unit selector"),
        ("Data-Visualization/claims", "Invalid unit selector"),
        ("data-visualization/../../etc", "Invalid unit selector"),
        ("data-visualization/claims-summary; rm -rf /", "Invalid unit selector"),
        ("data-visualization/missing", "does not exist"),
        ("hr-analytics/*", "matched no units"),
    ],
)
def test_selector_errors(sample_root, selector, message):
    with pytest.raises(SelectorError, match=message):
        resolve_selector(selector, discover_units(sample_root))
