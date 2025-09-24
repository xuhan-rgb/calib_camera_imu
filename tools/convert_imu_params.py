#!/usr/bin/env python3
"""IMU Parameter Conversion Tool.

Converts IMU parameters exported by `imu_utils` into the Kalibr YAML schema.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import Any, Dict

import yaml

AXIS_ALIASES = {
    "avg": "avg-axis",
    "average": "avg-axis",
    "avg-axis": "avg-axis",
    "x": "x-axis",
    "x-axis": "x-axis",
    "y": "y-axis",
    "y-axis": "y-axis",
    "z": "z-axis",
    "z-axis": "z-axis",
}


def _read_imu_utils_yaml(path: Path) -> Dict[str, Any]:
    """Load an `imu_utils` YAML file while tolerating OpenCV style headers."""
    raw_text = path.read_text(encoding="utf-8")
    lines = raw_text.splitlines()
    if lines and lines[0].startswith("%YAML"):
        raw_text = "\n".join(lines[1:])
    return yaml.safe_load(raw_text)


def _resolve_axis(axis: str) -> str:
    """Normalise user supplied axis aliases to imu_utils keys."""
    key = axis.strip().lower()
    if key not in AXIS_ALIASES:
        raise ValueError(
            "Unsupported axis '{axis}'. Choose from: avg, x, y, z".format(axis=axis)
        )
    return AXIS_ALIASES[key]


def convert_imu_param_to_kalibr(
    input_file: Path,
    output_file: Path,
    rate_hz: int,
    rostopic: str,
    axis: str,
) -> Dict[str, Any]:
    """Convert IMU parameters from imu_utils format to Kalibr format."""
    if rate_hz <= 0:
        raise ValueError("IMU rate must be a positive integer")
    if not rostopic:
        raise ValueError("ROS topic must not be empty")

    imu_data = _read_imu_utils_yaml(input_file)
    axis_key = _resolve_axis(axis)

    try:
        gyr_section = imu_data["Gyr"][axis_key]
        acc_section = imu_data["Acc"][axis_key]
    except KeyError as exc:  # pragma: no cover - defensive messaging
        raise KeyError(f"Missing expected section {exc} in {input_file}") from exc

    kalibr_data: Dict[str, Any] = {
        "update_rate": int(rate_hz),
        "gyroscope_noise_density": float(gyr_section["gyr_n"]),
        "accelerometer_noise_density": float(acc_section["acc_n"]),
        "gyroscope_random_walk": float(gyr_section["gyr_w"]),
        "accelerometer_random_walk": float(acc_section["acc_w"]),
        "rostopic": rostopic,
        "source_axis": axis_key,
    }

    output_file.parent.mkdir(parents=True, exist_ok=True)
    output_file.write_text(
        yaml.safe_dump(kalibr_data, sort_keys=False, default_flow_style=False),
        encoding="utf-8",
    )

    print(f"✓ Converted {input_file} -> {output_file} (axis: {axis_key})")
    return kalibr_data


def build_parser() -> argparse.ArgumentParser:
    return argparse.ArgumentParser(
        description="Convert IMU parameters from imu_utils to Kalibr format",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )


def main(argv: list[str] | None = None) -> None:
    parser = build_parser()
    parser.add_argument("input_file", type=Path, help="Input imu_utils parameter file")
    parser.add_argument("output_file", type=Path, help="Output Kalibr parameter file")
    parser.add_argument("--rate", type=int, default=200, help="IMU sampling rate in Hz")
    parser.add_argument("--topic", default="/imu/data_raw", help="ROS topic name")
    parser.add_argument(
        "--axis",
        default="avg",
        help="Axis statistics to export: avg, x, y, or z",
    )
    parser.add_argument("--verbose", "-v", action="store_true", help="Print parameter details")

    args = parser.parse_args(argv)

    try:
        params = convert_imu_param_to_kalibr(
            args.input_file,
            args.output_file,
            args.rate,
            args.topic,
            args.axis,
        )

        if args.verbose:
            print("IMU Parameters:")
            for key, value in params.items():
                print(f"  {key}: {value}")
    except FileNotFoundError as exc:
        print(f"Error: File not found - {exc}", file=sys.stderr)
        sys.exit(1)
    except (KeyError, ValueError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(2)
    except Exception as exc:  # pragma: no cover - best effort for unexpected errors
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(3)


if __name__ == "__main__":
    main()
