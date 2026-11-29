---
description: "Use when adding or changing Berry/Python tests, mocks, or test fixtures in this repository."
applyTo: "tests/**"
---

# Test Guidelines

- Mirror the CI baseline in `.github/workflows/tests.yml`; that workflow is the portable source of truth for test commands.
- Run Berry tests with `./berry/berry -m tests:. tests/test_gateway.be`, `tests/test_sensors.be`, and `tests/test_webui.be`.
- Run Python tests with `python3 -m unittest discover -s tests -p "test_*.py" -v`.
- Keep mocks in `tests/` faithful to the firmware API; a passing mock does not prove firmware routing, heap usage, Referer behavior, or hardware movement.
- Use tolerances for floating-point comparisons, especially calibration and sensor math.
- Add or update fixtures when register maps, sensor payloads, or web routes change.
