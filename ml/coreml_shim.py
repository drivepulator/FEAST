"""Lets coremltools convert and save an ML program on Windows.

coremltools ships its converter as plain Python, but two small native modules only for macOS and Linux:
`libmilstoragepython` (writes `weight.bin`) and `libmodelpackage` (writes the `.mlpackage` folder).
This file stands in for both with plain Python, following the MIL blob format (64-byte header, a 64-byte
block before each array starting 0xDEADBEEF, everything 64-byte aligned) and the package manifest.
On macOS and Linux the real modules are used and this file does nothing.

Install on Windows: `pip download coremltools --no-deps --only-binary=:all: --platform manylinux2014_x86_64
--python-version 3.11` and unzip the wheel into site-packages (see ml/README.md).
"""

import json
import os
import shutil
import struct
import sys
import types
import uuid

import numpy as np

ALIGN = 64
SENTINEL = 0xDEADBEEF
# MILBlob BlobDataType values (mlmodel/src/MILBlob/Blob/StorageFormat.hpp).
DTYPES = {
    "fp16": 1, "float": 2, "uint8": 3, "int8": 4, "bf16": 5, "int16": 6, "uint16": 7,
    "int4": 8, "uint1": 9, "uint2": 10, "uint4": 11, "uint3": 12, "uint6": 13, "int32": 14, "uint32": 15,
}


class BlobWriter:
    def __init__(self, path, truncate_file=True):
        self.path = path
        if truncate_file or not os.path.exists(path):
            with open(path, "wb") as f:
                f.write(struct.pack("<II7Q", 0, 2, *([0] * 7)))

    def _write(self, kind, data, bits=None):
        raw = np.ascontiguousarray(data)
        if bits is not None:  # sub-byte types: pack low bits first
            vals = raw.astype(np.uint8).ravel()
            bitstr = np.unpackbits(vals[:, None], axis=1, bitorder="little")[:, :bits].ravel()
            pad = (-len(bitstr)) % 8
            payload = np.packbits(np.concatenate([bitstr, np.zeros(pad, np.uint8)]), bitorder="little").tobytes()
            pad_bits = pad
        else:
            payload = raw.tobytes()
            pad_bits = 0
        with open(self.path, "r+b") as f:
            f.seek(0, os.SEEK_END)
            end = f.tell()
            meta = (end + ALIGN - 1) // ALIGN * ALIGN
            f.write(b"\0" * (meta - end))
            data_at = meta + ALIGN
            f.write(struct.pack("<IIQQQ4Q", SENTINEL, DTYPES[kind], len(payload), data_at, pad_bits, 0, 0, 0, 0))
            f.write(payload)
            f.seek(0)
            count = struct.unpack("<I", f.read(4))[0]
            f.seek(0)
            f.write(struct.pack("<I", count + 1))
        return meta

    def write_float_data(self, d): return self._write("float", np.asarray(d, np.float32))
    def write_fp16_data(self, d): return self._write("fp16", np.asarray(d, np.uint16))
    def write_uint8_data(self, d): return self._write("uint8", np.asarray(d, np.uint8))
    def write_int8_data(self, d): return self._write("int8", np.asarray(d, np.int8))
    def write_uint16_data(self, d): return self._write("uint16", np.asarray(d, np.uint16))
    def write_int16_data(self, d): return self._write("int16", np.asarray(d, np.int16))
    def write_int32_data(self, d): return self._write("int32", np.asarray(d, np.int32))
    def write_uint32_data(self, d): return self._write("uint32", np.asarray(d, np.uint32))
    def write_int4_data(self, d): return self._write("int4", np.asarray(d).astype(np.int8) & 0xF, bits=4)
    def write_uint1_data(self, d): return self._write("uint1", d, bits=1)
    def write_uint2_data(self, d): return self._write("uint2", d, bits=2)
    def write_uint3_data(self, d): return self._write("uint3", d, bits=3)
    def write_uint4_data(self, d): return self._write("uint4", d, bits=4)
    def write_uint6_data(self, d): return self._write("uint6", d, bits=6)


class BlobReader:
    def __init__(self, path):
        with open(path, "rb") as f:
            self.data = f.read()

    def _read(self, offset, dtype):
        _, _, size, at = struct.unpack("<IIQQ", self.data[offset:offset + 24])
        return np.frombuffer(self.data[at:at + size], dtype)

    def read_float_data(self, o): return self._read(o, np.float32)
    def read_fp16_data(self, o): return self._read(o, np.uint16)
    def read_uint8_data(self, o): return self._read(o, np.uint8)
    def read_int8_data(self, o): return self._read(o, np.int8)
    def read_int32_data(self, o): return self._read(o, np.int32)


class _Item:
    def __init__(self, root, entry):
        self._path = os.path.join(root, "Data", entry["path"])
        self._entry = entry

    def path(self): return self._path
    def name(self): return self._entry["name"]
    def author(self): return self._entry["author"]


class ModelPackage:
    def __init__(self, path):
        self.root = path
        self.manifest_path = os.path.join(path, "Manifest.json")
        if os.path.exists(self.manifest_path):
            with open(self.manifest_path) as f:
                self.manifest = json.load(f)
        else:
            os.makedirs(os.path.join(path, "Data"), exist_ok=True)
            self.manifest = {"fileFormatVersion": "1.0.0", "itemInfoEntries": {}}
            self._save()

    def _save(self):
        with open(self.manifest_path, "w") as f:
            json.dump(self.manifest, f, indent=4)

    def _add(self, src, name, author, description):
        rel = f"{author}/{name}"
        dst = os.path.join(self.root, "Data", author, name)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.isdir(src):
            shutil.copytree(src, dst, dirs_exist_ok=True)
        else:
            shutil.copyfile(src, dst)
        key = str(uuid.uuid4()).upper()
        self.manifest["itemInfoEntries"][key] = {"author": author, "description": description, "name": name, "path": rel}
        self._save()
        return key

    def setRootModel(self, src, name, author, description):
        self.manifest["rootModelIdentifier"] = self._add(src, name, author, description)
        self._save()

    def addItem(self, src, name, author, description):
        return self._add(src, name, author, description)

    def getRootModel(self):
        return _Item(self.root, self.manifest["itemInfoEntries"][self.manifest["rootModelIdentifier"]])

    def findItemByNameAuthor(self, name, author):
        for e in self.manifest["itemInfoEntries"].values():
            if e["name"] == name and e["author"] == author:
                return _Item(self.root, e)
        return None

    @staticmethod
    def isValid(path):
        return os.path.exists(os.path.join(path, "Manifest.json"))


def _create_mlpackage(proto_spec, weights_dir=None, package_path=None):
    """Same as coremltools.models.utils._create_mlpackage, without a temp file held open (Windows can't reopen it)."""
    import tempfile
    if package_path is None:
        package_path = tempfile.mkdtemp(suffix=".mlpackage")
    if os.path.exists(package_path):
        shutil.rmtree(package_path)
    package = ModelPackage(package_path)
    fd, spec = tempfile.mkstemp(suffix=".mlmodel")
    with os.fdopen(fd, "wb") as f:
        f.write(proto_spec.SerializeToString())
    package.setRootModel(spec, "model.mlmodel", "com.apple.CoreML", "CoreML Model Specification")
    os.remove(spec)
    if weights_dir is not None:
        package.addItem(weights_dir, "weights", "com.apple.CoreML", "CoreML Model Weights")
    return package_path


def install():
    """Call before `import coremltools`. Does nothing where the native modules load."""
    if sys.platform != "win32":
        return
    storage = types.ModuleType("coremltools.libmilstoragepython")
    storage._BlobStorageWriter = BlobWriter
    storage._BlobStorageReader = BlobReader
    package = types.ModuleType("coremltools.libmodelpackage")
    package.ModelPackage = ModelPackage
    sys.modules["coremltools.libmilstoragepython"] = storage
    sys.modules["coremltools.libmodelpackage"] = package
    import coremltools.models.model as m
    import coremltools.models.utils as u
    u._create_mlpackage = _create_mlpackage
    m._create_mlpackage = _create_mlpackage
    # The weight file's path inside the model is built with os.path.join, which gives
    # "@model_path/weights\weight.bin" on Windows; Core ML needs forward slashes.
    import coremltools.converters.mil.backend.mil.load as load
    original = load.create_file_value_tensor

    def create_file_value_tensor(file_name, offset, dim, data_type):
        return original(file_name=file_name.replace("\\", "/"), offset=offset, dim=dim, data_type=data_type)

    load.create_file_value_tensor = create_file_value_tensor
