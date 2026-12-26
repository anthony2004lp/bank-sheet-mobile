import uvicorn

from .config import Settings

if __name__ == "__main__":
    uvicorn.run("app.main:app", host="0.0.0.0", port=Settings().port,
                workers=1, access_log=False)
