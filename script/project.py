from pathlib import Path
import json
ids={}
def uid(name):return ids.setdefault(name,'%024X'%(len(ids)+1))
objs={}
def add(identifier,kind,**props):
    objs[uid(identifier)]=dict(isa=kind,**props);return uid(identifier)
files=[];builds=[]
for f in sorted(Path('Sources/VocalFoundry').glob('*.swift')):
    ref=add(str(f),'PBXFileReference',lastKnownFileType='sourcecode.swift',path=str(f),sourceTree='SOURCE_ROOT')
    files.append(ref);builds.append(add('build'+str(f),'PBXBuildFile',fileRef=ref))
resources=[]
for f,t in [('Engine','folder'),('Artwork.icns','image.icns')]:
    ref=add(f,'PBXFileReference',lastKnownFileType=t,path=f,sourceTree='SOURCE_ROOT')
    files.append(ref);resources.append(add('build'+f,'PBXBuildFile',fileRef=ref))
app=add('product','PBXFileReference',explicitFileType='wrapper.application',includeInIndex=0,path='VocalFoundry.app',sourceTree='BUILT_PRODUCTS_DIR')
group=add('main','PBXGroup',children=files+[app],sourceTree='<group>')
phases=[add(name,name,buildActionMask=2147483647,files=items,runOnlyForDeploymentPostprocessing=0) for name,items in [('PBXSourcesBuildPhase',builds),('PBXFrameworksBuildPhase',[]),('PBXResourcesBuildPhase',resources)]]
def config(scope):
    conf=[]
    for typ in ['Debug','Release']:
        settings=dict(PRODUCT_NAME='VocalFoundry',MACOSX_DEPLOYMENT_TARGET='14.0',SDKROOT='macosx',ARCHS='arm64',SWIFT_VERSION='6.0',INFOPLIST_FILE='Info.plist',PRODUCT_BUNDLE_IDENTIFIER='ro.myprofile.VocalFoundry',CODE_SIGN_IDENTITY='-',SWIFT_OPTIMIZATION_LEVEL='-Onone' if typ=='Debug' else '-O')
        conf.append(add(scope+typ,'XCBuildConfiguration',name=typ,buildSettings=settings))
    return add(scope,'XCConfigurationList',buildConfigurations=conf,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
target=add('app','PBXNativeTarget',buildConfigurationList=config('productConfig'),buildPhases=phases,buildRules=[],dependencies=[],name='VocalFoundry',productName='VocalFoundry',productReference=app,productType='com.apple.product-type.application')
root=add('root','PBXProject',buildConfigurationList=config('projectConfig'),compatibilityVersion='Xcode 14.0',developmentRegion='en',knownRegions=['en','Base'],mainGroup=group,projectDirPath='',projectRoot='',targets=[target])
Path('VocalFoundry.xcodeproj/project.pbxproj').write_text(json.dumps(dict(archiveVersion=1,classes={},objectVersion=56,objects=objs,rootObject=root),indent=2))
