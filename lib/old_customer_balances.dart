import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

// Isolated local pilot. Never writes to the existing sales database.
class OldCustomerBalancesPage extends StatefulWidget {
  const OldCustomerBalancesPage({super.key});
  @override
  State<OldCustomerBalancesPage> createState() => _OldCustomerBalancesPageState();
}
class _OldCustomerBalancesPageState extends State<OldCustomerBalancesPage> {
  static const key = 'livestock_old_balances_pilot_v1';
  List<Map<String,dynamic>> rows = [];
  bool ready = false;
  bool busy = false;
  String money(int cents) => 'PHP ${(cents / 100).toStringAsFixed(2)}';
  int remaining(Map<String,dynamic> r) => (r['amount'] as int) - (r['payments'] as List).fold<int>(0,(s,p)=>s+(p['amount'] as int));
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(key) ?? '[]') as List;
      if (mounted) setState(() { rows = raw.map((r)=>Map<String,dynamic>.from(r as Map)).toList(); ready = true; });
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cannot read old balances: $e'))); }
  }
  Future<void> save(List<Map<String,dynamic>> next) async {
    if (busy) return;
    setState(()=>busy=true);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(key,jsonEncode(next))) { throw StateError('Save failed'); }
      if (mounted) setState(()=>rows=next);
    } catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Save failed: $e'))); }
    finally { if(mounted) setState(()=>busy=false); }
  }
  Future<void> entry([Map<String,dynamic>? existing]) async {
    final name=TextEditingController(); final amount=TextEditingController(); final note=TextEditingController();
    final form=GlobalKey<FormState>();
    var date=DateTime.now();
    final result=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:Text(existing==null?'Add old balance':'Collect old balance'),
      content:Form(key:form,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(existing==null) TextFormField(controller:name,decoration:const InputDecoration(labelText:'Customer name'),validator:(v)=>v==null||v.trim().isEmpty?'Required':null),
        TextFormField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount (PHP)'),validator:(v){ final n=double.tryParse(v??''); if(n==null||!n.isFinite||n<=0||n>9999999999||!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v??'')) return 'Enter a positive amount (up to 2 decimals)'; if(existing!=null&&(n*100).round()>remaining(existing)) return 'Exceeds outstanding balance'; return null; }),
        TextFormField(controller:note,decoration:const InputDecoration(labelText:'Remarks / reference')),
        TextButton(onPressed:() async { final picked=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime(1900),lastDate:DateTime.now()); if(picked!=null&&ctx.mounted) update(()=>date=picked); },child:Text('Date: ${date.toIso8601String().substring(0,10)}')),
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:(){if(form.currentState!.validate()) Navigator.pop(ctx,true);},child:const Text('Save'))],
    )));
    if(result==true&&mounted){
      final cents=(double.parse(amount.text)*100).round(); final day=date.toIso8601String().substring(0,10);
      final next=rows.map((r)=>Map<String,dynamic>.from(r)).toList();
      if(existing==null){next.add({'id':'${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1<<30)}','name':name.text.trim(),'amount':cents,'date':day,'note':note.text,'payments':[]});}
      else { final r=next.firstWhere((r)=>r['id']==existing['id']); r['payments']=[...(r['payments'] as List),{'amount':cents,'date':day,'note':note.text}]; }
      await save(next);
    }
    name.dispose(); amount.dispose(); note.dispose();
  }
  Future<void> report() async {
    final doc=pw.Document();
    doc.addPage(pw.MultiPage(build:(_)=>[pw.Header(level:0,text:'Old Customer Balances - LOCAL PILOT'),pw.Text('Separate from new sales'),...rows.expand((r)=>[pw.Text('${r['name']} | ${r['date']} | Opening ${money(r['amount'] as int)} | Remaining ${money(remaining(r))}'),... (r['payments'] as List).map((p)=>pw.Text('  Collection ${p['date']}: ${money(p['amount'] as int)}'))]),pw.Text('Total outstanding: ${money(rows.fold<int>(0,(s,r)=>s+remaining(r)))}')]));
    await Printing.layoutPdf(onLayout:(_) => doc.save());
  }
  @override
  Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(20),children:[
    Text('Old Customer Balances',style:Theme.of(context).textTheme.headlineSmall),
    const Text('LOCAL PILOT ONLY — not synchronized or included in existing backups. Use sample records only.'),
    if(!ready) const LinearProgressIndicator(),
    if(ready)...[
      Text('Outstanding: ${money(rows.fold<int>(0,(s,r)=>s+remaining(r)))}'),
      FilledButton(onPressed:busy?null:()=>entry(),child:const Text('Add old balance')),
      OutlinedButton(onPressed:busy?null:report,child:const Text('Print separate report')),
      ...rows.map((r)=>Card(child:ExpansionTile(title:Text(r['name'] as String),subtitle:Text('${r['date']} | Balance: ${money(remaining(r))}'),children:[Text('Opening: ${money(r['amount'] as int)}'),Text(r['note'] as String),...(r['payments'] as List).map((p)=>ListTile(title:Text(money(p['amount'] as int)),subtitle:Text('${p['date']} ${p['note']}'))),TextButton(onPressed:busy||remaining(r)<=0?null:()=>entry(r),child:const Text('Record payment'))]))),
    ],
  ]);
}
