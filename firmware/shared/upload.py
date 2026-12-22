"""Wireless update with the installed espota tool, keeping the password out of the logs."""
from pathlib import Path
import runpy
import sys

if __name__ == "__main__":
    script, board, *args = sys.argv[1:]
    key = (Path.home() / ".config" / "espresso-hub" / (board + ".key")).read_text().strip()
    sys.exit(runpy.run_path(script)["main"]([script, *args, "--auth", key]))
else:
    Import("env")
    if env.subst("$UPLOAD_PROTOCOL") == "espota":
        env.Replace(UPLOADCMD='"$PYTHONEXE" "../shared/upload.py" "$UPLOADER" "' + Path(env.subst("$PROJECT_DIR")).name
                    + '" --progress -i "$UPLOAD_PORT" -f "$SOURCE"')
