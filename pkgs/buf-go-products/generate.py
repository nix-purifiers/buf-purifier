# SPDX-License-Identifier: MIT
"""Use the native Go plugin and Go manifest editor without guessing imports."""
import hashlib,json,subprocess,sys
from pathlib import Path
producer,out,spec,protoc,include,plugin,go,runtime_source=sys.argv[1:9]
producer,out=Path(producer),Path(out)
model=json.loads(Path(spec).read_text());schemas=(producer/'schemas').resolve()
for entry in model['entrypoints']:
 path=(schemas/entry).resolve(strict=True)
 if not path.is_relative_to(schemas) or not path.is_file():raise ValueError('Go entrypoint is outside exported schemas')
module=out/'module';module.mkdir(parents=True)
command = [
    protoc, '-I' + str(schemas), '-I' + include, '--plugin=protoc-gen-go=' + plugin,
    '--descriptor_set_out=' + str(out / 'descriptor.binpb'), '--include_imports',
    '--go_out=' + str(module), '--go_opt=module=' + model['modulePath'],
]
grpc = model.get('grpc', False)
if grpc:
    grpc_plugin = model['grpcGenerator']
    command += [
        '--plugin=protoc-gen-go-grpc=' + grpc_plugin, '--go-grpc_out=' + str(module),
        '--go-grpc_opt=module=' + model['modulePath'],
    ]
command.extend(model['entrypoints'])
subprocess.run(command,cwd=schemas,check=True)
files=list(module.rglob('*.go'))
if not files:raise ValueError('native Go plugin produced no module sources')
if grpc and not any(path.name.endswith('_grpc.pb.go') for path in files):
    raise ValueError('native Go gRPC plugin produced no service stubs')
sdk=json.loads(subprocess.check_output([go,'mod','edit','-json',str(Path(runtime_source)/'go.mod')],text=True))
if sdk['Module']['Path']!='google.golang.org/protobuf':raise ValueError('Go plugin runtime source is not the native protobuf module')
version=subprocess.check_output([plugin,'--version'],text=True).strip()
if not version.startswith('protoc-gen-go v'):raise ValueError('native Go plugin version is not identifiable')
subprocess.run([go,'mod','init',model['modulePath']],cwd=module,check=True)
go_version = model['grpcGoVersion'] if grpc else sdk['Go']
protobuf_version = version.split()[-1]
subprocess.run([go, 'mod', 'edit', '-go=' + go_version,
                '-require=' + sdk['Module']['Path'] + '@' + protobuf_version], cwd=module, check=True)
supplied={}
for catalog_path in sys.argv[9:]:
 catalog=json.loads(Path(catalog_path).read_text())
 if catalog['format']!='go':raise ValueError('dependency is not a native Go module repository')
 for item in catalog['modules']:
  if item['path'] in supplied and supplied[item['path']]!=item['version']:raise ValueError('conflicting supplied Go module versions')
  supplied[item['path']]=item['version']
for name,required_version in sorted(supplied.items()):
 subprocess.run([go,'mod','edit','-require='+name+'@'+required_version],cwd=module,check=True)

record={'producer':str(producer),'descriptorSha256':hashlib.sha256((out/'descriptor.binpb').read_bytes()).hexdigest(),'modulePath':model['modulePath'],'entrypoints':model['entrypoints'],'generatorVersion':version,'runtimeModule':sdk['Module']['Path'],'runtimeGoVersion':sdk['Go'],'suppliedModules':supplied,'command':command,'generated':[{'path':str(p.relative_to(module)),'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(files)]}
if grpc:
    if 'google.golang.org/grpc' not in supplied:
        raise ValueError('Go gRPC requires google.golang.org/grpc in the supplied Go proxy')
    if supplied.get(sdk['Module']['Path']) != protobuf_version:
        raise ValueError('Go gRPC requires the original Go Protobuf version selected by the generator')
    record['grpcGeneratorVersion'] = subprocess.check_output([grpc_plugin, '--version'], text=True).strip()
    record['grpcRuntimeVersion'] = supplied['google.golang.org/grpc']
    record['generatedGoVersion'] = go_version
(out/'go-products.json').write_text(json.dumps(record,sort_keys=True,indent=2)+'\n')
