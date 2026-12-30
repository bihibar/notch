# Writes the two shortcuts unsigned. Then, for each: shortcuts sign --mode anyone --input "X.unsigned.shortcut" --output "X.shortcut"
import plistlib,uuid,sys
OBJ='\ufffc'
def U(): return str(uuid.uuid4()).upper()
def out(u,name,agg=None):
    d={'Type':'ActionOutput','OutputUUID':u,'OutputName':name}
    if agg: d['Aggrandizements']=agg
    return d
def tok(v): return {'Value':{'string':OBJ,'attachmentsByRange':{'{0, 1}':v}},'WFSerializationType':'WFTextTokenString'}
def att(v): return {'Value':v,'WFSerializationType':'WFTextTokenAttachment'}
INP={'Type':'ExtensionInput'}
def app(i): return {'TeamIdentifier':'0000000000','BundleIdentifier':'com.apple.clock','Name':'Clock','AppIntentIdentifier':i}
def act(i,**p): return {'WFWorkflowActionIdentifier':i,'WFWorkflowActionParameters':p}
def wf(actions): return {'WFWorkflowActions':actions,'WFWorkflowClientVersion':'4000','WFWorkflowMinimumClientVersion':900,'WFWorkflowMinimumClientVersionString':'900',
 'WFWorkflowHasShortcutInputVariables':True,'WFWorkflowIcon':{'WFWorkflowIconStartColor':4282601983,'WFWorkflowIconGlyphNumber':59771},'WFWorkflowImportQuestions':[],
 'WFWorkflowInputContentItemClasses':['WFStringContentItem','WFGenericFileContentItem'],'WFWorkflowOutputContentItemClasses':[],'WFWorkflowTypes':[],
 'WFQuickActionSurfaces':[]}
n=U()
timer=wf([act('is.workflow.actions.detect.number',WFInput=att(INP),UUID=n),
 act('is.workflow.actions.timer.start',UUID=U(),WFDuration={'Value':{'Unit':'sec','Magnitude':out(n,'Numbers')},'WFSerializationType':'WFQuantityFieldValue'})])
# alarm: input text is two lines, HH:mm then the label
s,t,l,d=U(),U(),U(),U()
alarm=wf([act('is.workflow.actions.text.split',text=att(INP),UUID=s),
 act('is.workflow.actions.getitemfromlist',WFInput=att(out(s,'Split Text')),WFItemSpecifier='First Item',UUID=t),
 act('is.workflow.actions.getitemfromlist',WFInput=att(out(s,'Split Text')),WFItemSpecifier='Last Item',UUID=l),
 act('is.workflow.actions.detect.date',WFInput=att(out(t,'Item from List')),UUID=d),
 act('com.apple.clock.CreateAlarmIntent',UUID=U(),AppIntentDescriptor=app('CreateAlarmIntent'),dateComponents=att(out(d,'Dates')),name=tok(out(l,'Item from List')),allowsSnooze=True,ShowWhenRun=False)])
for nme,w in(('Notch Timer',timer),('Notch Alarm',alarm)): plistlib.dump(w,open(nme+'.unsigned.shortcut','wb'),fmt=plistlib.FMT_BINARY)
