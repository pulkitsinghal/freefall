"""A step the app refused stops the task with the real reason, not a generic one.

23 Dec 2026: a click on a toolbar button was refused and the user saw only
"command failed or denied", so nobody could tell what to fix.
"""

import pytest

from freefall.server.dispatch import REFUSAL_REASONS, refusal_reason


@pytest.mark.parametrize("code", sorted(REFUSAL_REASONS))
def test_known_refusals_are_explained_with_their_code(code):
    assert refusal_reason(f"{code}: detail") == f"{REFUSAL_REASONS[code]} ({code})"


def test_client_text_never_reaches_the_reason():
    assert "Secret App" not in refusal_reason("off_target_window: blocked by Secret App")
    assert refusal_reason("something Secret App said") == "command failed or denied"


def test_a_denied_step_says_so():
    assert refusal_reason(None, "deny").startswith("that step was not allowed")
    assert refusal_reason(None) == refusal_reason(5) == "command failed or denied"
