"""Run the API: python -m hollywool_bff (host/port from HW_HOST / HW_PORT)."""

import os

import uvicorn


def main() -> None:
    uvicorn.run(
        "hollywool_bff.main:app",
        host=os.environ.get("HW_HOST", "127.0.0.1"),
        port=int(os.environ.get("HW_PORT", "8080")),
        proxy_headers=True,
        access_log=False,
    )


if __name__ == "__main__":
    main()
