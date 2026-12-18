"""PNG orientation must agree with the pixels after metadata is stripped."""
from pathlib import Path
import io
import tempfile
import zipfile
from PIL import Image, ImageChops, ImageOps
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent

def run():
    with tempfile.TemporaryDirectory(dir=here) as tmp, sync_playwright() as pw:
        root = Path(tmp)
        originals = []
        image = Image.new('RGB', (67, 43))
        image.putdata([((x*7) % 256, (y*11) % 256, (x+y) % 256)
                       for y in range(image.height) for x in range(image.width)])
        for value in range(1, 9):
            exif = Image.Exif()
            exif[274] = value
            exif[271] = 'Synthetic camera'
            file = root / f'O{value}.png'
            image.save(file, exif=exif)
            originals.append(file)
        br = pw.chromium.launch(channel='chrome', headless=True)
        page = br.new_page(offline=True, accept_downloads=True)
        page.goto((here / 'offline.html').as_uri())
        page.locator('[data-tool=privacy]').click()
        page.set_input_files('#choose', originals)
        page.wait_for_selector('.filetitle')
        page.locator('[data-do=run]').click()
        page.wait_for_selector('.state.done', timeout=45000)
        with page.expect_download() as dl:
            page.locator('a[download]').first.click()
        path = root / 'clean.zip'
        dl.value.save_as(path)
        with zipfile.ZipFile(path) as archive:
            assert len(archive.namelist()) == 8
            for index, src in enumerate(originals, 1):
                with Image.open(src) as raw:
                    expected = ImageOps.exif_transpose(raw).convert('RGB')
                data = archive.read(f'O{index}_清除EXIF.png')
                with Image.open(io.BytesIO(data)) as output:
                    assert output.size == expected.size and not output.getexif(), index
                    assert not ImageChops.difference(expected, output.convert('RGB')).getbbox(), index
        print('PNG EXIF orientations 1-8 passed: dimensions, pixels and tag removal')
        br.close()

if __name__ == '__main__':
    run()
