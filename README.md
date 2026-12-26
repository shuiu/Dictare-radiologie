# Dictare radiologică

Pagina: https://shuiu.github.io/Dictare-radiologie/

Dictare în română cu text în timp real, verificare, apoi publicare. Microfonul este citit direct de pagină, iar vocea este transcrisă de un model care rulează în browser: sunetul nu pleacă de pe dispozitiv. Rapoartele rămân în browser. Variantă de probă: nu introduce date reale de pacient.

La prima folosire se descarcă circa 135 MB.

## Licențe
- Recunoașterea vocală: [Jackrabbit 110M (Romanian)](https://huggingface.co/surogate/jackrabbit-110m-ro), Surogate/Invergent, [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/), **numai uz necomercial**. Derivat din nvidia/parakeet-tdt_ctc-110m (CC BY 4.0). Modificări: exportat în ONNX, comprimat la 8 biți, împărțit în bucăți (`motor/enc.*.bin`, `pred.onnx`, `joint.onnx`).
- [ONNX Runtime Web](https://github.com/microsoft/onnxruntime), MIT. În `ort-wasm-simd-threaded.mjs` este redusă memoria maximă cerută, ca să pornească pe iPhone.
- [Silero VAD](https://github.com/snakers4/silero-vad), MIT.
- Dicționarul de cuvinte: derivat din dicționarul Hunspell pentru română, GPL/LGPL/MPL.
