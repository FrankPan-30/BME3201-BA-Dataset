function write_dashboard_status(app,path)
% Local observation only; no external commands or fabricated samples.
if ~isvalid(app)||~isgraphics(app.Figure),return;end
s=app.getStatus();s.SnapshotTime=char(datetime('now','Format','yyyy-MM-dd HH:mm:ss'));
s.SessionKind=s.TestKind;
s.CalibrationParameters=app.Metrics.Calibration;
s.RecentPose=app.Metrics.recentPose(10);
fid=fopen([path '.tmp'],'w');if fid<0,return;end
try
    fwrite(fid,jsonencode(s,'PrettyPrint',true),'char');fclose(fid);
    movefile([path '.tmp'],path,'f');
catch err
    try,fclose(fid);catch,end
    warning('FixtureStatus:Write','%s',err.message);
end
end
