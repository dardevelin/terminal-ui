#!/usr/bin/env python3
"""check_doc_pages.py must find every published page that says nothing.

Each case hands the checker a DocC coverage report, as
``--experimental-documentation-coverage`` writes it, and asserts what it
reports: a symbol page without an abstract, nothing for one with an abstract
or for an article, and nothing for the pages the compiler writes that no
source line can document.

Run::

    python3 tools/tests/test_check_doc_pages.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import sys
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import check_doc_pages as checker  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402


def page(path: str, kind: str = "Instance Property", abstract: bool = False,
         symbol: bool = True, module: str = "TerminalUI") -> dict:
    title = path.rsplit("/", 1)[-1]
    return {
        "kind": {"name": kind, "isSymbol": symbol},
        "hasAbstract": abstract,
        "title": title,
        "referencePath": f"doc://{module}/documentation/{module}/{path}",
    }


def a_page_with_nothing_to_say_is_reported() -> None:
    [finding] = checker.naked_pages([page("Edge/top", "Enumeration Case")])
    assert finding == "Edge/top (Enumeration Case)", finding


def a_documented_page_passes() -> None:
    assert checker.naked_pages([page("Edge/top", abstract=True)]) == []


def an_article_is_not_a_symbol() -> None:
    assert checker.naked_pages([page("GettingStarted", "Article", symbol=False)]) == []


def a_synthesized_decoder_is_not_ours_to_document() -> None:
    assert checker.naked_pages([page("CellSlice/init(from:)", "Initializer")]) == []


def a_macro_projection_is_not_ours_to_document() -> None:
    # `@TaskLocal` writes `$currentNode`; newer DocC publishes it, older
    # DocC does not, and neither gives it a line to comment.
    assert checker.naked_pages([page("GraphContext/$currentNode", "Type Property")]) == []


def a_hand_written_initializer_still_needs_words() -> None:
    [finding] = checker.naked_pages([page("MarkdownListItem/init(blocks:)", "Initializer")])
    assert finding.startswith("MarkdownListItem/init(blocks:)"), finding


def every_published_module_is_checked() -> None:
    assert "TerminalUI3D" in checker.TARGETS, checker.TARGETS
    assert "TerminalUIMaps" in checker.TARGETS, checker.TARGETS
    [finding] = checker.naked_pages([page("SceneView/init(_:)", "Initializer", module="TerminalUI3D")],
                                    "TerminalUI3D")
    assert finding == "TerminalUI3D/SceneView/init(_:) (Initializer)", finding


def warnings_are_counted() -> None:
    log = "warning: 'Gone' doesn't exist at '/TerminalUI/Thing'\nnote: fine\nwarning: another\n"
    assert checker.docc_warnings(log) == [
        "warning: 'Gone' doesn't exist at '/TerminalUI/Thing'", "warning: another"]


def a_warning_names_the_file_it_is_about() -> None:
    log = ("warning: Link in document summary will not be displayed\n"
           " --> Articles/Performance.md:8:11-8:52\n"
           "6 | builds\n"
           "warning: another\n")
    assert checker.docc_warnings(log) == [
        "warning: Link in document summary will not be displayed --> Articles/Performance.md:8:11-8:52",
        "warning: another"], checker.docc_warnings(log)


def a_link_in_an_articles_summary_is_found() -> None:
    # DocC drops it from the pages that list the article. Swift 6.2's says so
    # and 6.4's does not, so the check reads the article itself.
    for link in ("<doc:Performance>", "[a page](https://example.com)", "<https://example.com>"):
        assert checker.summary_has_link(f"\n# Title\n\nWhat it is,\nsee {link}.\n\n## Overview\n"), link


def a_link_below_an_articles_summary_passes() -> None:
    assert not checker.summary_has_link(
        "# Title\n\nWhat ``Text`` is.\n\nSee <doc:Performance>.\n")
    assert not checker.summary_has_link("# Title\n\n## Overview\n\nSee <doc:Performance>.\n")


def no_published_article_links_from_its_summary() -> None:
    assert checker.linked_summaries() == [], checker.linked_summaries()


CASES: list[tuple[str, Callable[[], None]]] = [
    ("a page with nothing to say is reported", a_page_with_nothing_to_say_is_reported),
    ("a documented page passes", a_documented_page_passes),
    ("an article is not a symbol", an_article_is_not_a_symbol),
    ("a synthesized decoder is not ours to document", a_synthesized_decoder_is_not_ours_to_document),
    ("a macro's projection is not ours to document", a_macro_projection_is_not_ours_to_document),
    ("every published module is checked", every_published_module_is_checked),
    ("a hand-written initializer still needs words", a_hand_written_initializer_still_needs_words),
    ("warnings are counted", warnings_are_counted),
    ("a warning names the file it is about", a_warning_names_the_file_it_is_about),
    ("a link in an article's summary is found", a_link_in_an_articles_summary_is_found),
    ("a link below an article's summary passes", a_link_below_an_articles_summary_passes),
    ("no published article links from its summary", no_published_article_links_from_its_summary),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
